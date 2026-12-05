#!/usr/bin/env bash
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CLIENT="$ROOT/scripts/client.sh"
command -v jq >/dev/null
command -v curl >/dev/null
bash -n "$CLIENT"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/nd-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
op=$(sed -n "s/^OPS=.\(.*\).$/\1/p" "$CLIENT" | awk "{print \$1}")
out=$(env -i PATH="$PATH" CODDY_HOME=/nonexistent "$CLIENT" check "$op" 2>/dev/null || true)
[ "$(printf '%s' "$out" | jq -r .status)" = blocked ]
if env -i PATH="$PATH" "$CLIENT" run list --state "$ROOT/state.json" --output "$tmp/out.json" >/dev/null 2>&1; then exit 1; fi
out=$(env -i PATH="$PATH" "$CLIENT" run list --state "$tmp/state.json" --output "$tmp/out.json" 2>/dev/null || true)
[ ! -e "$tmp/state.json" ] || { echo 'unexpected network state' >&2; exit 1; }
op=$(sed -n "s/^OPS=.\(.*\).$/\1/p" "$CLIENT" | awk "{print \$1}")
out=$(env -i PATH="$PATH" "$CLIENT" check "$op" 2>/dev/null || true)
[ "$(printf "%s" "$out" | jq -r .status)" = blocked ]
echo ok
