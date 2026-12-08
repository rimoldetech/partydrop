#!/bin/sh
# check-template.sh: confirm that the config template embedded in both
# launchers matches copyparty.conf.in byte for byte (line endings aside).
# Exits non-zero and prints a diff on any drift.
set -eu

missing=""
for c in sed tr cmp diff mktemp dirname; do
    command -v "$c" >/dev/null 2>&1 || missing="$missing $c"
done
if [ -n "$missing" ]; then
    printf 'Missing required commands:%s\n' "$missing" >&2
    exit 1
fi

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P) || exit 1
tmp=$(mktemp "${TMPDIR:-/tmp}/pd-check.XXXXXX")
# Unquoted glob on purpose: removes the .canon and .out files too.
trap 'rm -f -- "$tmp" "$tmp".*' EXIT

# Lines between the >>> and <<< markers, minus the opening line (cat <<'...'
# or $script:ConfTemplate = @') and the closing line (the heredoc delimiter or '@).
extract() {
    LC_ALL=C tr -d '\r' <"$1" |
        LC_ALL=C sed -n '/^# >>> copyparty.conf.in$/,/^# <<< copyparty.conf.in$/p' |
        LC_ALL=C sed '1,2d' | LC_ALL=C sed '$d' | LC_ALL=C sed '$d'
}

LC_ALL=C tr -d '\r' <"$root/copyparty.conf.in" >"$tmp.canon"
status=0
for f in partydrop.sh partydrop.ps1; do
    extract "$root/$f" >"$tmp.out"
    if [ ! -s "$tmp.out" ]; then
        printf 'MISSING: no template markers found in %s\n' "$f" >&2
        status=1
    elif cmp -s "$tmp.canon" "$tmp.out"; then
        printf 'ok: %s\n' "$f"
    else
        printf 'DRIFT: %s does not match copyparty.conf.in\n' "$f" >&2
        diff -u "$tmp.canon" "$tmp.out" >&2 || :
        status=1
    fi
done
exit "$status"
