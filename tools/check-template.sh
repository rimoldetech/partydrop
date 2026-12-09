#!/bin/sh
# check-template.sh: confirm that the templates embedded in both launchers
# (copyparty.conf.in and custom.conf.in) match the files in the repo byte for
# byte, line endings aside. Exits non-zero and prints a diff on any drift.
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

# Lines between the ">>> NAME" and "<<< NAME" markers, minus the opening line
# (cat <<'...' or $script:... = @') and the closing line (the heredoc
# delimiter or '@).
extract() { # file template-name
    LC_ALL=C tr -d '\r' <"$1" |
        LC_ALL=C sed -n "/^# >>> $2\$/,/^# [<][<][<] $2\$/p" |
        LC_ALL=C sed '1,2d' | LC_ALL=C sed '$d' | LC_ALL=C sed '$d'
}

status=0
for tmpl in copyparty.conf.in custom.conf.in; do
    LC_ALL=C tr -d '\r' <"$root/$tmpl" >"$tmp.canon"
    for f in partydrop.sh partydrop.ps1; do
        extract "$root/$f" "$tmpl" >"$tmp.out"
        if [ ! -s "$tmp.out" ]; then
            printf 'MISSING: no %s markers found in %s\n' "$tmpl" "$f" >&2
            status=1
        elif cmp -s "$tmp.canon" "$tmp.out"; then
            printf 'ok: %s in %s\n' "$tmpl" "$f"
        else
            printf 'DRIFT: %s in %s does not match the repo copy\n' "$tmpl" "$f" >&2
            diff -u "$tmp.canon" "$tmp.out" >&2 || :
            status=1
        fi
    done
done
exit "$status"
