#!/bin/sh
# POSIX shell runtime for neuraldeep-tts. Requires bash, curl and jq; never reads .env.
set -efu
SERVICE='tts'
OWN_KEY='NEURALDEEP_TTS_API_KEY'
OPS='speak'
HUB='https://api.neuraldeep.ru/v1'
BOOKS='https://neuraldeep.ru/api/v1/books'
usage() { cat <<USAGE
Usage: scripts/client.sh {check|run|resume} OPERATION [--payload FILE] [--state FILE] [--output FILE] [--wallet-limit RUB] [--timeout SEC]
Supported operations: speak
Read-only books retrieval is implemented. Billed inference and Drift execution are fail-closed until their shell billing contract is verified.
USAGE
}
fail() { jq -cn --arg service "$SERVICE" --arg operation "${OPERATION:-unknown}" --arg error "$1" '{status:"blocked",service:$service,operation:$operation,errors:[$error]}'; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || { echo "missing dependency: $1" >&2; exit 127; }; }
json_file() { [ -f "$1" ] && [ ! -L "$1" ] && jq -e 'type == "object"' "$1" >/dev/null 2>&1; }
outside_checkout() { case "$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)/$(basename "$1")" in "$(cd "$(dirname "$0")/.." && pwd -P)"/*) return 1;; esac; return 0; }
valid_operation() { case " $OPS " in *" $1 "*) return 0;; esac; return 1; }
state_json() { jq -cn --arg service "$SERVICE" --arg operation "$OPERATION" --arg status "$1" --arg error "${2:-}" '{task_id:"standalone",service:$service,operation:$operation,status:$status,provider_job_id:null,artifacts:[],quota_observed:null,timeouts:{},errors:(if $error=="" then [] else [$error] end),updated_at:(now|todateiso8601)}'; }
write_state() { umask 077; (set -C; printf '%s\n' "$1" > "$STATE") 2>/dev/null || fail 'State already exists or is not a regular private file; reconcile instead of resubmitting'; }
api_key() { key_value=; eval "key_value=\${$OWN_KEY-}"; if [ -n "$key_value" ]; then printf '%s' "$key_value"; elif [ "$SERVICE" != drift ] && [ -n "${NEURALDEEP_API_KEY-}" ]; then printf '%s' "$NEURALDEEP_API_KEY"; else return 1; fi; }
main() {
  case "${1:-}" in -h|--help) usage; exit 0;; esac
  [ "$#" -ge 2 ] || { usage; exit 2; }; COMMAND=$1; OPERATION=$2; shift 2
  case "$COMMAND" in check|run|resume) ;; *) usage; exit 2;; esac
  PAYLOAD=''; STATE='job-state.json'; OUTPUT='result.bin'; WALLET=''; TIMEOUT=120
  while [ "$#" -gt 0 ]; do case "$1" in
    --payload) [ "$#" -gt 1 ] || fail 'Missing --payload value'; PAYLOAD=$2; shift 2;;
    --state) [ "$#" -gt 1 ] || fail 'Missing --state value'; STATE=$2; shift 2;;
    --output) [ "$#" -gt 1 ] || fail 'Missing --output value'; OUTPUT=$2; shift 2;;
    --wallet-limit) [ "$#" -gt 1 ] || fail 'Missing --wallet-limit value'; WALLET=$2; shift 2;;
    --timeout) [ "$#" -gt 1 ] || fail 'Missing --timeout value'; TIMEOUT=$2; shift 2;;
    *) fail "Unknown argument: $1";; esac; done
  valid_operation "$OPERATION" || fail 'Operation is not supported by this skill'
  need curl; need jq
  case "$COMMAND" in check)
    [ -n "$PAYLOAD" ] && { json_file "$PAYLOAD" || fail 'Payload must be a regular JSON object file'; }
    if [ "$SERVICE" = books ]; then state_json ready ''; else state_json blocked 'Authenticated billing/preflight contract is unverified; operation remains blocked'; fi; exit 0;;
  esac
  [ "$COMMAND" = resume ] && fail 'Only music resume is supported, and its provider job contract is not verified'
  [ -n "$STATE" ] && outside_checkout "$STATE" || fail 'State must be outside the skill checkout'
  [ -n "$OUTPUT" ] && outside_checkout "$OUTPUT" || fail 'Output must be outside the skill checkout'
  [ -n "$PAYLOAD" ] || [ "$OPERATION" = list ] || fail 'Private JSON payload is required'
  [ -z "$PAYLOAD" ] || { json_file "$PAYLOAD" || fail 'Payload must be a regular JSON object file'; }
  [ ! -e "$STATE" ] || fail 'State already exists; reconcile instead of resubmitting'
  [ ! -e "$OUTPUT" ] || fail 'Output already exists; choose a new artifact path'
  [ "$SERVICE" = books ] || fail 'Billed inference and remote Drift execution are blocked by contract'
  KEY=$(api_key) || fail "No configured credential; add $OWN_KEY to the private environment"
  URL=$BOOKS
  case "$OPERATION" in list) :;; toc|chapter|search)
    [ -n "$PAYLOAD" ] || fail 'Private JSON payload is required'
    SLUG=$(jq -r '.slug // "agenty-vajbkoding"' "$PAYLOAD")
    case "$SLUG" in ''|*[!A-Za-z0-9._-]*) fail 'Invalid book slug';; esac
    URL=$BOOKS/$SLUG/$OPERATION
    [ "$OPERATION" = search ] && Q=$(jq -r '.q // empty' "$PAYLOAD") && [ -n "$Q" ] && URL="$URL?mode=fts&q=$(jq -rn --arg q "$Q" '$q|@uri')&limit=$(jq -r '.limit // 5' "$PAYLOAD")";;
  esac
  STATE_JSON=$(state_json retrieving '')
  write_state "$STATE_JSON"
  TMP=$(mktemp "${TMPDIR:-/tmp}/nd.XXXXXX"); trap 'rm -f "$TMP"' EXIT
  CODE=$(curl --fail-with-body --silent --show-error --max-time "$TIMEOUT" -H "Authorization: Bearer $KEY" -H 'Accept: application/json' -w '%{http_code}' -o "$TMP" "$URL") || { state_json reconciliation_required 'Request failed; preserve state and reconcile' > "$STATE"; exit 1; }
  [ "$CODE" = 200 ] || { state_json poll_error "HTTP $CODE; preserve state and reconcile" > "$STATE"; exit 1; }
  jq -e . "$TMP" > "$OUTPUT" || { state_json reconciliation_required 'Response was not strict JSON' > "$STATE"; exit 1; }
  SHA=$(sha256sum "$OUTPUT" | awk '{print $1}')
  jq -cn --arg service "$SERVICE" --arg operation "$OPERATION" --arg url "$URL" --arg sha "$SHA" '{task_id:"standalone",service:$service,operation:$operation,status:"completed",provider_job_id:null,artifacts:[{path:"artifact",sha256:$sha,provenance:{url:$url,trust:"untrusted_data"}}],quota_observed:null,timeouts:{},errors:[],updated_at:(now|todateiso8601)}' > "$STATE"
  cat "$STATE"
}
main "$@"
