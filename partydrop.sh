#!/bin/sh
# partydrop.sh: share this folder with copyparty, over the LAN and
# optionally through a Cloudflare quick tunnel. Linux and macOS.
#
# https://github.com/rimoldetech/partydrop
# SPDX-License-Identifier: MIT
#
# Everything partydrop downloads or writes lives in pdd/ next to this script.
# Not meant for permanent deployments: start it, move files, stop it.

set -eu

PD_VERSION=2.0.3
PY_SERIES=3.15
api_base=${PARTYDROP_API_BASE:-https://api.github.com}
self_repo=rimoldetech/partydrop

port=3923
tunnel=ask
local_only=0
offline=0
clipboard=1
reuse_login=0
share_arg=""
self_update=0

usage() {
    printf '%s\n' \
        "partydrop $PD_VERSION" \
        "" \
        "Usage: partydrop.sh [-t | -T] [-l] [-p PORT] [-d DIR] [-o | -u] [-n] [-r] [-h]" \
        "" \
        "Shares the folder this script sits in (or DIR) with copyparty, over the LAN" \
        "and optionally through a Cloudflare quick tunnel." \
        "" \
        "  -t        start the tunnel without asking" \
        "  -T        skip the tunnel without asking" \
        "  -l        local only: listen on 127.0.0.1 and ::1, no LAN access" \
        "  -p PORT   port to listen on (default 3923)" \
        "  -d DIR    share DIR instead of the folder this script sits in" \
        "  -o        offline: skip update checks, use what is already in pdd/" \
        "  -u        update partydrop without asking when a new version is out" \
        "  -n        do not copy the login to the clipboard" \
        "  -r        reuse the username and password from the last run" \
        "  -h        show this help" \
        "" \
        "The tunnel is a Cloudflare quick tunnel. Starting one means agreeing to" \
        "Cloudflare's terms: https://www.cloudflare.com/website-terms/"
}

if [ -t 1 ]; then
    c_info=$(printf '\033[36m')
    c_ok=$(printf '\033[32m')
    c_bold=$(printf '\033[33m')
    c_off=$(printf '\033[0m')
else
    c_info="" c_ok="" c_bold="" c_off=""
fi
if [ -t 2 ]; then
    c_warn=$(printf '\033[33m')
    c_err=$(printf '\033[31m')
    c_eoff=$(printf '\033[0m')
else
    c_warn="" c_err="" c_eoff=""
fi

info() { printf '%s%s%s\n' "$c_info" "$*" "$c_off"; }
warn() { printf '%sWarning: %s%s\n' "$c_warn" "$*" "$c_eoff" >&2; }
die() {
    printf '%sError: %s%s\n' "$c_err" "$*" "$c_eoff" >&2
    exit 1
}

# --------------------------------------------------------------------------
# Flags
# --------------------------------------------------------------------------
seen_t=0
seen_T=0
seen_d=0
while getopts tTlp:onrd:uh opt; do
    case $opt in
        t) seen_t=1 ;;
        T) seen_T=1 ;;
        l) local_only=1 ;;
        p) port=$OPTARG ;;
        o) offline=1 ;;
        n) clipboard=0 ;;
        r) reuse_login=1 ;;
        d)
            seen_d=1
            share_arg=$OPTARG
            ;;
        u) self_update=1 ;;
        h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
[ "$#" -eq 0 ] || die "Unexpected argument: $1 (see -h)"
[ "$seen_t$seen_T" != 11 ] || die "-t and -T cannot be used together."
[ "$offline$self_update" != 11 ] || die "-o and -u cannot be used together."
[ "$seen_d" -eq 0 ] || [ -n "$share_arg" ] || die "-d needs a folder."
if [ "$seen_t" -eq 1 ]; then tunnel=yes; fi
if [ "$seen_T" -eq 1 ]; then tunnel=no; fi
case $port in
    '' | *[!0-9]*) die "Port must be a number: $port" ;;
esac
[ "$port" -ge 1 ] && [ "$port" -le 65535 ] || die "Port must be between 1 and 65535: $port"

os=$(uname -s)
arch=$(uname -m)
case $os in
    Linux | Darwin) ;;
    *) die "partydrop.sh supports Linux and macOS. On Windows, use partydrop.ps1." ;;
esac

# --------------------------------------------------------------------------
# Required commands
# --------------------------------------------------------------------------
missing=""
for c in uname mktemp sed tr dd tar gzip chmod cp mv rm mkdir sleep cat tail dirname basename sort; do
    command -v "$c" >/dev/null 2>&1 || missing="$missing $c"
done
# Every downloader that's installed, in order of preference: wget, then curl.
# fetch() falls back to the next one when one fails. macOS has no wget out of
# the box, so it uses curl.
fetchers=""
if command -v wget >/dev/null 2>&1; then fetchers=wget; fi
if command -v curl >/dev/null 2>&1; then fetchers="$fetchers curl"; fi
if [ -z "$fetchers" ]; then missing="$missing wget-or-curl"; fi
# GNU wget (and wget2) retry 20 times by default; -t 3 keeps a bad connection
# from stalling for minutes. BusyBox wget has no -t and doesn't retry anyway.
wget_gnu=0
case $(wget --version 2>/dev/null) in
    *"GNU Wget"*) wget_gnu=1 ;;
esac
if command -v sha256sum >/dev/null 2>&1; then
    hasher=sha256sum
elif command -v shasum >/dev/null 2>&1; then
    hasher=shasum
elif command -v openssl >/dev/null 2>&1; then
    hasher=openssl
else
    hasher=""
    missing="$missing sha256sum-or-shasum-or-openssl"
fi
[ -z "$missing" ] || die "Missing required commands:$missing"

# --------------------------------------------------------------------------
# Paths and containment
# --------------------------------------------------------------------------
# real_dir dir -> prints the folder's full path, spelled the way it is on disk.
# The shell's own pwd keeps the letter case it was given, and on macOS copyparty
# answers 404 to everything when that isn't the folder's own.
real_dir() {
    CDPATH='' cd -- "$1" || return 1
    env pwd -P 2>/dev/null || pwd -P
}

root=$(real_dir "$(dirname -- "$0")") || die "Cannot find the script folder."
self_name=$(basename -- "$0")
pdd=$root/pdd
vfile=$pdd/versions.txt
cp_bin=$pdd/copyparty-sfx.py
cf_bin=$pdd/cloudflared
cf_log=$pdd/cf.log

mkdir -p -- "$pdd/state" "$pdd/tmp" "$pdd/pip-cache" || die "Cannot create $pdd"
# Only for this user: the login is in here, and so is copyparty's ses.db,
# which is as good as the password.
chmod 700 "$pdd" 2>/dev/null ||
    warn "Could not make pdd/ private, so other accounts on this computer may be able to read the login in it. Either this disk has no permissions (FAT, exFAT), or pdd/ belongs to someone else."

# conf_safe text -> 0 when copyparty can read it back from its config as is.
# copyparty cuts a line at "  #" (a comment), strips trailing spaces, and
# treats ${...} in a volume path as a per-user placeholder.
nl='
'
conf_safe() {
    case $1 in
        *"  #"* | *"\${"* | *"$nl"* | *[[:space:]]) return 1 ;;
    esac
    return 0
}

# is_inside dir parent -> 0 when dir is parent or somewhere below it, with
# below_parent set to the way down ("a/b/", or "" when they're the same).
# Compares the folders themselves (-ef) and not their names, since one folder
# can be spelled several ways: another letter case on macOS, or a bind mount.
is_inside() {
    up=$1
    below_parent=""
    while :; do
        # shellcheck disable=SC3013 # in POSIX since 2024, and in every sh here
        if [ "$up" -ef "$2" ]; then return 0; fi
        [ "$up" != / ] || return 1
        below_parent=${up##*/}/$below_parent
        up=${up%/*}
        up=${up:-/}
    done
}

# The shared folder. mask_on is 1 when pdd/ is inside it, so pdd/ and the
# launchers need hiding; mask_prefix is where they sit, relative to it ("" when
# the shared folder is the script folder).
share=$root
if [ "$seen_d" -eq 1 ]; then
    [ -d "$share_arg" ] || die "-d: not a folder: $share_arg"
    share=$(real_dir "$share_arg") || die "-d: cannot open $share_arg"
fi
if is_inside "$share" "$pdd"; then
    die "-d: cannot share pdd/ or a folder inside it, since that's where the login is kept: $share"
fi
mask_on=0
mask_prefix=""
if is_inside "$root" "$share"; then
    mask_on=1
    mask_prefix=$below_parent
    # Same folder, spelled another way: go by the script's own spelling.
    if [ -z "$mask_prefix" ]; then share=$root; fi
fi
if [ "$share" != "$root" ] && ! conf_safe "$share"; then
    die "-d: copyparty cannot read this path from its config (it has two spaces before a #, a \${, or ends in a space): $share"
fi
if ! conf_safe "$mask_prefix"; then
    die "-d: copyparty cannot read the path to the script folder from its config (it has two spaces before a #, a \${, or ends in a space): $mask_prefix"
fi

# From here on, work in pdd/. Python looks for modules in the current folder
# first, and partydrop is usually started from the shared one, where a visitor
# could have left a file with the right name. Every path above is a full one.
cd -- "$pdd" || die "Cannot enter $pdd"

# Every path copyparty, Python and pip would write to outside pdd/.
# PRTY_XD: copyparty-sfx.py unpacks to ~/.cache unless told otherwise.
XDG_CONFIG_HOME=$pdd/state
TMPDIR=$pdd/tmp
PRTY_XD=$pdd/tmp
PIP_CACHE_DIR=$pdd/pip-cache
PIP_DISABLE_PIP_VERSION_CHECK=1
PYTHONNOUSERSITE=1
export XDG_CONFIG_HOME TMPDIR PRTY_XD PIP_CACHE_DIR PIP_DISABLE_PIP_VERSION_CHECK PYTHONNOUSERSITE

cf_pid=""
tunnel_url=""

stop_tunnel() {
    if [ -n "$cf_pid" ]; then
        kill "$cf_pid" 2>/dev/null || :
        wait "$cf_pid" 2>/dev/null || :
        cf_pid=""
    fi
}

# shellcheck disable=SC2329 # called from the EXIT trap
cleanup() {
    stop_tunnel
    # Unquoted on purpose: the glob should expand to our own temp files.
    rm -f -- "$pdd"/tmp/pd-* 2>/dev/null || :
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------
# fetch_with tool url dest [token] -> 0 on success, exit code in fetch_rc
fetch_with() {
    fetch_rc=0
    case $1 in
        curl)
            if [ -n "${4:-}" ]; then
                curl -fsSL --connect-timeout 15 --retry 2 \
                    -H "Authorization: Bearer $4" -o "$3" "$2" || fetch_rc=$?
            else
                curl -fsSL --connect-timeout 15 --retry 2 -o "$3" "$2" || fetch_rc=$?
            fi
            ;;
        wget)
            # Positional parameters hold the options, since POSIX sh has no
            # arrays; the url, dest and token are saved first.
            fw_url=$2 fw_dest=$3 fw_token=${4:-}
            set -- -q -T 15
            if [ "$wget_gnu" -eq 1 ]; then set -- "$@" -t 3; fi
            if [ -n "$fw_token" ]; then set -- "$@" --header "Authorization: Bearer $fw_token"; fi
            wget "$@" -O "$fw_dest" "$fw_url" || fetch_rc=$?
            ;;
    esac
    [ "$fetch_rc" -eq 0 ]
}

# fetch_reason tool exit-code -> what went wrong, in plain words
fetch_reason() {
    case $1:$2 in
        curl:6 | wget:4) printf '%s' "could not look up the server name; check the internet connection and DNS" ;;
        curl:7) printf '%s' "could not connect to the server" ;;
        curl:22 | wget:8) printf '%s' "the server answered with an error, such as GitHub's rate limit" ;;
        curl:23 | wget:3) printf '%s' "could not write the download into $pdd/tmp; check free space and permissions there. A security policy such as AppArmor or SELinux can also block this, especially for folders like ~/bin" ;;
        curl:28) printf '%s' "the connection timed out" ;;
        curl:35 | curl:60 | curl:77 | wget:5) printf '%s' "a TLS or certificate problem" ;;
        *) printf 'exit code %s' "$2" ;;
    esac
}

# fetch url dest [token]
# Tries each downloader in turn (wget first, then curl). On failure, fetch_err says what went wrong
# with each one.
fetch() {
    fetch_err=""
    for f in $fetchers; do # unquoted on purpose: one word per downloader
        rm -f -- "$2"
        if fetch_with "$f" "$1" "$2" "${3:-}"; then
            if [ -n "$fetch_err" ]; then
                warn "$fetch_err; $f worked instead."
            fi
            fetch_err=""
            return 0
        fi
        fetch_err="${fetch_err:+$fetch_err; }$f failed ($(fetch_reason "$f" "$fetch_rc"))"
    done
    rm -f -- "$2"
    return 1
}

# GitHub API calls. PARTYDROP_GITHUB_TOKEN, when set, raises the API rate
# limit (CI runners share IPs). It is only ever sent to api.github.com.
fetch_api() { # url dest
    if [ -n "${PARTYDROP_GITHUB_TOKEN:-}" ] && [ "$api_base" = https://api.github.com ]; then
        fetch "$1" "$2" "$PARTYDROP_GITHUB_TOKEN"
    else
        fetch "$1" "$2"
    fi
}

sha256_of() { # file -> lowercase hex digest
    case $hasher in
        sha256sum) out=$(sha256sum <"$1") ;;
        shasum) out=$(shasum -a 256 <"$1") ;;
        openssl)
            out=$(openssl dgst -sha256 <"$1")
            out=${out##* }
            ;;
    esac
    printf '%s\n' "${out%% *}" | LC_ALL=C tr 'A-F' 'a-f'
}

version_get() { # key -> tag, or nothing
    if [ -f "$vfile" ]; then
        LC_ALL=C sed -n "s/^$1=//p" "$vfile"
    fi
}

version_set() { # key tag
    vtmp=$(mktemp "$TMPDIR/pd-ver.XXXXXX")
    if [ -f "$vfile" ]; then
        LC_ALL=C sed "/^$1=/d" "$vfile" >"$vtmp"
    fi
    printf '%s=%s\n' "$1" "$2" >>"$vtmp"
    mv -f -- "$vtmp" "$vfile"
}

# random_string length charset
# Reads fixed 512-byte blocks from /dev/urandom instead of an endless stream:
# with SIGPIPE ignored (GitHub's macOS runners, some launchers), BSD tr never
# notices its reader is gone and spins forever. tr -dc keeps whole bytes that
# are in the set, so every character is equally likely.
random_string() {
    rs=""
    while [ "${#rs}" -lt "$1" ]; do
        rs=$rs$(dd if=/dev/urandom bs=512 count=1 2>/dev/null | LC_ALL=C tr -dc "$2")
    done
    # Strip one character at a time until $1 are left, then cut that tail off.
    rs_tail=$rs
    rs_i=0
    while [ "$rs_i" -lt "$1" ]; do
        rs_tail=${rs_tail#?}
        rs_i=$((rs_i + 1))
    done
    printf '%s\n' "${rs%"$rs_tail"}"
}

# copy_to_clipboard text -> 0 when a clipboard tool took it.
# pbcopy on macOS; wl-copy, xclip or xsel on a Linux desktop. Over SSH or on
# a server there is usually none, and that is fine. xclip and wl-copy stay
# behind to serve the clipboard, so their output goes nowhere near ours.
copy_to_clipboard() {
    if [ "$os" = Darwin ] && command -v pbcopy >/dev/null 2>&1; then
        printf '%s\n' "$1" | pbcopy
    elif [ -n "${WAYLAND_DISPLAY:-}" ] && command -v wl-copy >/dev/null 2>&1; then
        printf '%s\n' "$1" | wl-copy >/dev/null 2>&1
    elif [ -n "${DISPLAY:-}" ] && command -v xclip >/dev/null 2>&1; then
        printf '%s\n' "$1" | xclip -selection clipboard >/dev/null 2>&1
    elif [ -n "${DISPLAY:-}" ] && command -v xsel >/dev/null 2>&1; then
        printf '%s\n' "$1" | xsel --clipboard --input >/dev/null 2>&1
    else
        return 1
    fi
}

ask_yes_no() { # prompt [default y|n] -> 0 on yes
    printf '%s ' "$1"
    answer=""
    read -r answer || answer=""
    case $answer in
        [Yy] | [Yy][Ee][Ss]) return 0 ;;
        [Nn] | [Nn][Oo]) return 1 ;;
        '') [ "${2:-n}" = y ] ;;
        *) return 1 ;;
    esac
}

unpack_tgz() { # archive destdir
    rm -rf -- "$2"
    mkdir -p -- "$2"
    # tar -z is not POSIX, so gzip does the decompression.
    (cd -- "$2" && gzip -dc <"$1" | tar -xf -)
}

# Reads the latest release of GitHub repo $1 and picks the first asset whose
# name matches the glob $2. Sets rel_tag, rel_asset, rel_url, rel_digest.
# rel_digest is "-" when GitHub has no digest for the asset.
gh_release() {
    rel_tag="" rel_asset="" rel_url="" rel_digest="" fetch_err=""
    json=$(mktemp "$TMPDIR/pd-api.XXXXXX")
    if ! fetch_api "$api_base/repos/$1/releases/latest" "$json"; then
        rm -f -- "$json"
        return 1
    fi
    # Split on commas and braces so every key starts a line, whether GitHub
    # sends the JSON compact or pretty-printed.
    # shellcheck disable=SC2020 # three characters to three newlines, on purpose
    LC_ALL=C tr ',{}' '\n\n\n' <"$json" | LC_ALL=C sed -n \
        -e 's/^[[:space:]]*"tag_name":[[:space:]]*"\([^"]*\)".*/T \1/p' \
        -e 's/^[[:space:]]*"name":[[:space:]]*"\([^"]*\)".*/N \1/p' \
        -e 's/^[[:space:]]*"digest":[[:space:]]*"sha256:\([0-9a-fA-F]*\)".*/D \1/p' \
        -e 's/^[[:space:]]*"digest":[[:space:]]*null.*/D -/p' \
        -e 's/^[[:space:]]*"browser_download_url":[[:space:]]*"\([^"]*\)".*/U \1/p' \
        >"$json.parsed"
    in_asset=0
    while IFS=' ' read -r kind val; do
        case $kind in
            T)
                if [ -z "$rel_tag" ]; then rel_tag=$val; fi
                ;;
            N)
                in_asset=0
                if [ -z "$rel_asset" ]; then
                    # shellcheck disable=SC2254 # $2 is a glob on purpose
                    case $val in
                        *freethreaded*) ;;
                        $2)
                            in_asset=1
                            rel_asset=$val
                            ;;
                    esac
                fi
                ;;
            D)
                if [ "$in_asset" -eq 1 ]; then rel_digest=$(printf '%s\n' "$val" | LC_ALL=C tr 'A-F' 'a-f'); fi
                ;;
            U)
                if [ "$in_asset" -eq 1 ]; then rel_url=$val; fi
                ;;
        esac
    done <"$json.parsed"
    rm -f -- "$json" "$json.parsed"
    if [ -n "$rel_asset" ] && [ -z "$rel_digest" ]; then rel_digest=-; fi
    [ -n "$rel_tag" ]
}

# check_release key repo glob dest [downloaded-file]
# 0: dest should be downloaded (rel_* is set). 1: use dest as it is.
# downloaded-file is what GitHub's SHA256 is for, when that isn't dest itself.
check_release() {
    current=$(version_get "$1")
    if [ "$offline" -eq 1 ]; then
        [ -e "$4" ] || die "-o was given, but $4 is missing. Run once without -o first."
        return 1
    fi
    if ! gh_release "$2" "$3"; then
        why="${fetch_err:-GitHub sent an answer partydrop could not read}"
        if [ -e "$4" ]; then
            warn "Could not check $2 for updates: $why. Using ${current:-the existing copy}."
            return 1
        fi
        die "Could not get the latest release of $2 from GitHub: $why. There is no local copy to fall back on."
    fi
    if [ -z "$rel_url" ]; then
        if [ -e "$4" ]; then
            warn "No asset matching $3 in $2 $rel_tag. Using ${current:-the existing copy}."
            return 1
        fi
        die "No asset matching $3 in $2 $rel_tag."
    fi
    if [ -e "$4" ] && [ "$current" = "$rel_tag" ]; then
        # Checked on every start, not only after downloading: this file gets
        # run, and something may have changed it since.
        [ "$rel_digest" != - ] || return 1
        if [ -f "${5:-$4}" ]; then
            [ "$(sha256_of "${5:-$4}")" != "$rel_digest" ] || return 1
            warn "${5:-$4} is not the file GitHub lists for $1 $rel_tag. Deleting it and downloading it again."
        fi
        # Gone before the download, so a failed one can't fall back on it.
        rm -f -- "$4" "${5:-$4}"
    fi
    return 0
}

# download_verified url digest dest
download_verified() {
    rm -f -- "$3"
    if ! fetch "$1" "$3"; then
        rm -f -- "$3"
        warn "Download failed: $1: $fetch_err"
        return 1
    fi
    if [ "$2" = - ]; then
        rm -f -- "$3"
        warn "GitHub lists no SHA256 for $(basename -- "$1"), so there is nothing to check it against. Not using it."
        return 1
    fi
    got=$(sha256_of "$3")
    if [ "$got" != "$2" ]; then
        rm -f -- "$3"
        warn "SHA256 mismatch for $(basename -- "$1"). Expected $2, got $got."
        return 1
    fi
    return 0
}

# --------------------------------------------------------------------------
# partydrop's own updates
# --------------------------------------------------------------------------
# ver_parts version -> 0 and sets vp_1 vp_2 vp_3 vp_pre for X.Y.Z or
# X.Y.Z-something, with or without a leading v. 1 for anything else.
ver_parts() {
    vp_v=${1#v}
    vp_pre=""
    case $vp_v in
        *-*)
            vp_pre=${vp_v#*-}
            vp_v=${vp_v%%-*}
            ;;
    esac
    case $vp_v in
        *.*.*.*) return 1 ;;
        *.*.*) ;;
        *) return 1 ;;
    esac
    vp_1=${vp_v%%.*}
    vp_rest=${vp_v#*.}
    vp_2=${vp_rest%%.*}
    vp_3=${vp_rest#*.}
    for vp_n in "$vp_1" "$vp_2" "$vp_3"; do
        case $vp_n in
            '' | *[!0-9]*) return 1 ;;
        esac
    done
    return 0
}

# pre_newer a b -> 0 when pre-release label a comes after b: rc10 after rc9,
# going by the number at the end when the letters before it match.
pre_newer() {
    pa=${1%%[0-9]*}
    pb=${2%%[0-9]*}
    na=${1#"$pa"}
    nb=${2#"$pb"}
    if [ "$pa" = "$pb" ]; then
        case $na$nb in
            *[!0-9]*) ;;
            *)
                if [ -n "$na" ] && [ -n "$nb" ]; then
                    [ "$na" -gt "$nb" ]
                    return
                fi
                ;;
        esac
    fi
    [ "$1" != "$2" ] || return 1
    first=$(printf '%s\n%s\n' "$1" "$2" | LC_ALL=C sort | LC_ALL=C sed -n 1p)
    [ "$first" = "$2" ]
}

# version_newer a b -> 0 when version a is newer than b. A release beats its
# own pre-releases (1.3.0 is newer than 1.3.0-rc2). 1 when either is unreadable.
version_newer() {
    ver_parts "$2" || return 1
    b1=$vp_1 b2=$vp_2 b3=$vp_3 bpre=$vp_pre
    ver_parts "$1" || return 1
    if [ "$vp_1" -ne "$b1" ]; then
        [ "$vp_1" -gt "$b1" ]
        return
    fi
    if [ "$vp_2" -ne "$b2" ]; then
        [ "$vp_2" -gt "$b2" ]
        return
    fi
    if [ "$vp_3" -ne "$b3" ]; then
        [ "$vp_3" -gt "$b3" ]
        return
    fi
    if [ -z "$vp_pre" ]; then
        [ -n "$bpre" ]
        return
    fi
    [ -n "$bpre" ] || return 1
    pre_newer "$vp_pre" "$bpre"
}

# Starts the script again with the flags it was given, -d as a full path.
# Never returns. -u is left off: the new copy skips its own update check.
relaunch_self() {
    set --
    if [ "$seen_t" -eq 1 ]; then set -- "$@" -t; fi
    if [ "$seen_T" -eq 1 ]; then set -- "$@" -T; fi
    if [ "$local_only" -eq 1 ]; then set -- "$@" -l; fi
    if [ "$clipboard" -eq 0 ]; then set -- "$@" -n; fi
    if [ "$reuse_login" -eq 1 ]; then set -- "$@" -r; fi
    set -- "$@" -p "$port"
    if [ "$seen_d" -eq 1 ]; then set -- "$@" -d "$share"; fi
    PARTYDROP_JUST_UPDATED=1
    export PARTYDROP_JUST_UPDATED
    exec sh "$root/$self_name" "$@"
}

# Puts the downloaded release (already checked against its digest) in place of
# this script. The old one goes to pdd/ as a .old copy. 0 when replaced.
replace_self() { # downloaded-file new-version
    self=$root/$self_name
    got_v=$(LC_ALL=C sed -n 's/^PD_VERSION=//p' "$1")
    if [ "$got_v" != "$2" ]; then
        warn "The downloaded partydrop.sh says it is ${got_v:-no version at all}, not $2. Not updating."
        return 1
    fi
    if [ ! -w "$self" ] || [ ! -w "$root" ]; then
        warn "Cannot write to $self, so not updating. Download it yourself from https://github.com/$self_repo/releases/latest"
        return 1
    fi
    if ! cp -p -- "$self" "$pdd/$self_name.old"; then
        warn "Could not keep a copy of the current script in pdd/, so not updating."
        return 1
    fi
    # A new file moved over the old one, never the old one rewritten: the
    # shell running this script keeps reading the file it opened, and mv
    # leaves that file alone. cp -p first, so the new file keeps the old
    # one's permissions.
    self_new=$root/.$self_name.new
    if cp -p -- "$self" "$self_new" && cat -- "$1" >"$self_new" && mv -f -- "$self_new" "$self"; then
        return 0
    fi
    rm -f -- "$self_new"
    warn "Could not replace $self. It is unchanged."
    return 1
}

# Checks GitHub for a newer partydrop and, on a yes (or -u), replaces this
# script with it and starts it again with the same flags.
check_self_update() {
    if [ -n "${PARTYDROP_JUST_UPDATED:-}" ]; then
        # This is the new copy, started by the old one a moment ago.
        unset PARTYDROP_JUST_UPDATED
        return 0
    fi
    [ "$offline" -eq 0 ] || return 0
    if ! gh_release "$self_repo" partydrop.sh; then
        warn "Could not check for a newer partydrop: ${fetch_err:-GitHub sent an answer partydrop could not read}."
        return 0
    fi
    new_v=${rel_tag#v}
    version_newer "$new_v" "$PD_VERSION" || return 0
    info "partydrop $new_v is out (this is $PD_VERSION). What's new: https://github.com/$self_repo/releases/tag/$rel_tag"
    if [ -z "$rel_url" ]; then
        warn "That release has no partydrop.sh attached. Carrying on with $PD_VERSION."
        return 0
    fi
    if [ "$self_update" -eq 0 ]; then
        if [ ! -t 0 ]; then
            info "No terminal to ask on, so not updating. Use -u to update without asking."
            return 0
        fi
        ask_yes_no "Update $self_name now? [Y/n]" y || return 0
    fi
    self_dl=$pdd/tmp/pd-self.sh
    if ! download_verified "$rel_url" "$rel_digest" "$self_dl"; then
        warn "Could not download partydrop $new_v. Carrying on with $PD_VERSION."
        return 0
    fi
    if ! replace_self "$self_dl" "$new_v"; then
        rm -f -- "$self_dl"
        return 0
    fi
    rm -f -- "$self_dl"
    info "Updated $self_name from $PD_VERSION to $new_v. The old one is in pdd/$self_name.old. Starting the new one..."
    relaunch_self
}

# --------------------------------------------------------------------------
# Python
# --------------------------------------------------------------------------
py_usable() { # interpreter -> 0 if 3.10 or newer
    "$1" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' >/dev/null 2>&1
}

find_python() {
    base_py=""
    if [ -x "$pdd/python/bin/python3" ] && py_usable "$pdd/python/bin/python3"; then
        base_py=$pdd/python/bin/python3
        return 0
    fi
    sys_py=$(command -v python3 2>/dev/null) || return 0
    if [ "$os" = Darwin ] && [ "$sys_py" = /usr/bin/python3 ] &&
        ! xcode-select -p >/dev/null 2>&1; then
        # Without the Command Line Tools this is a stub that pops up an
        # install dialog, so do not even run it.
        return 0
    fi
    if py_usable "$sys_py"; then
        base_py=$sys_py
    fi
}

python_triple() {
    triple=""
    case $os in
        Linux)
            libc=gnu
            for f in /lib/ld-musl-*; do
                if [ -e "$f" ]; then libc=musl; fi
                break
            done
            case $arch in
                x86_64 | amd64) triple=x86_64-unknown-linux-$libc ;;
                aarch64 | arm64) triple=aarch64-unknown-linux-$libc ;;
                armv7*)
                    if [ "$libc" = gnu ]; then triple=armv7-unknown-linux-gnueabihf; fi
                    ;;
            esac
            ;;
        Darwin)
            case $arch in
                x86_64) triple=x86_64-apple-darwin ;;
                arm64 | aarch64) triple=aarch64-apple-darwin ;;
            esac
            ;;
    esac
}

ensure_standalone_python() {
    python_triple
    [ -n "$triple" ] || die "No standalone Python build for $os $arch. Install python3 (3.10 or newer) and run again."
    [ "$offline" -eq 0 ] || die "No usable Python, and -o stops partydrop from downloading one."
    gh_release astral-sh/python-build-standalone \
        "cpython-$PY_SERIES.*-$triple-install_only_stripped.tar.gz" ||
        die "Could not get the latest python-build-standalone release from GitHub: ${fetch_err:-GitHub sent an answer partydrop could not read}."
    [ -n "$rel_url" ] || die "No Python $PY_SERIES build for $triple in python-build-standalone $rel_tag."
    info "Downloading standalone Python ($rel_asset)..."
    py_part=$pdd/tmp/python.tar.gz
    download_verified "$rel_url" "$rel_digest" "$py_part" || die "Could not download Python."
    unpack_tgz "$py_part" "$pdd/tmp/python-unpack" || :
    rm -f -- "$py_part"
    [ -x "$pdd/tmp/python-unpack/python/bin/python3" ] || die "Unpacking Python failed."
    rm -rf -- "$pdd/python"
    mv -- "$pdd/tmp/python-unpack/python" "$pdd/python"
    rm -rf -- "$pdd/tmp/python-unpack"
    version_set python "$rel_tag"
    base_py=$pdd/python/bin/python3
}

venv_py=$pdd/venv/bin/python3

venv_ok() {
    [ -x "$venv_py" ] && "$venv_py" -c 'import sys' >/dev/null 2>&1
}

make_venv() {
    rm -rf -- "$pdd/venv"
    if "$base_py" -m venv -- "$pdd/venv" >/dev/null 2>&1 && venv_ok; then
        return 0
    fi
    rm -rf -- "$pdd/venv"
    return 1
}

ensure_venv() {
    need_pkgs=$cp_updated
    if ! venv_ok; then
        if [ -d "$pdd/venv" ]; then
            info "The Python environment in pdd/venv is broken (folder moved or Python upgraded). Rebuilding it."
        fi
        if [ -z "$base_py" ]; then ensure_standalone_python; fi
        info "Creating the Python environment in pdd/venv..."
        if ! make_venv; then
            if [ "$base_py" = "$pdd/python/bin/python3" ]; then
                die "Could not create a venv with the standalone Python."
            fi
            warn "$base_py cannot create a venv (Debian and Ubuntu need python3-venv for that). Using a standalone Python instead."
            ensure_standalone_python
            make_venv || die "Could not create a venv with the standalone Python."
        fi
        need_pkgs=1
    fi
    if [ "$need_pkgs" -eq 0 ] && ! "$venv_py" -c 'import PIL, mutagen' >/dev/null 2>&1; then
        need_pkgs=1
    fi
    if [ "$need_pkgs" -eq 1 ]; then
        if [ "$offline" -eq 1 ]; then
            warn "Offline, so Pillow and mutagen were not installed. Thumbnails and media tags may be off."
        else
            info "Installing Pillow and mutagen into pdd/venv..."
            if ! "$venv_py" -m pip install --upgrade --quiet Pillow mutagen; then
                warn "pip failed. copyparty will start without thumbnails and media tags."
            fi
        fi
    fi
}

# --------------------------------------------------------------------------
# copyparty and cloudflared
# --------------------------------------------------------------------------
ensure_copyparty() {
    cp_updated=0
    if check_release copyparty 9001/copyparty copyparty-sfx.py "$cp_bin"; then
        info "Downloading copyparty $rel_tag..."
        if download_verified "$rel_url" "$rel_digest" "$cp_bin.part"; then
            mv -f -- "$cp_bin.part" "$cp_bin"
            version_set copyparty "$rel_tag"
            cp_updated=1
        elif [ -e "$cp_bin" ]; then
            warn "Keeping the existing copyparty."
        else
            die "Could not download copyparty."
        fi
    fi
}

ensure_cloudflared() {
    cf_asset=""
    case $os/$arch in
        Linux/x86_64 | Linux/amd64) cf_asset=cloudflared-linux-amd64 ;;
        Linux/aarch64 | Linux/arm64) cf_asset=cloudflared-linux-arm64 ;;
        Linux/armv7*) cf_asset=cloudflared-linux-armhf ;;
        Linux/armv6*) cf_asset=cloudflared-linux-arm ;;
        Linux/i?86) cf_asset=cloudflared-linux-386 ;;
        Darwin/x86_64) cf_asset=cloudflared-darwin-amd64.tgz ;;
        Darwin/arm64 | Darwin/aarch64) cf_asset=cloudflared-darwin-arm64.tgz ;;
    esac
    [ -n "$cf_asset" ] || die "No cloudflared build for $os $arch."
    # On macOS cloudflared comes in an archive, and GitHub's SHA256 is for that.
    # So the archive is kept, to check on every start.
    cf_file=$cf_bin
    case $cf_asset in
        *.tgz) cf_file=$pdd/cloudflared.tgz ;;
    esac
    if check_release cloudflared cloudflare/cloudflared "$cf_asset" "$cf_bin" "$cf_file"; then
        info "Downloading cloudflared $rel_tag..."
        if download_verified "$rel_url" "$rel_digest" "$cf_file.part"; then
            chmod 755 "$cf_file.part"
            mv -f -- "$cf_file.part" "$cf_file"
            if [ "$cf_file" != "$cf_bin" ]; then unpack_cloudflared; fi
            version_set cloudflared "$rel_tag"
        elif [ -e "$cf_bin" ]; then
            warn "Keeping the existing cloudflared."
        else
            die "Could not download cloudflared."
        fi
    elif [ "$cf_file" != "$cf_bin" ] && [ -f "$cf_file" ]; then
        # Unpacked again each time, so what runs is what was checked.
        unpack_cloudflared
    fi
}

unpack_cloudflared() { # cf_file, the macOS archive -> cf_bin
    unpack_tgz "$cf_file" "$pdd/tmp/cloudflared-unpack" || :
    [ -f "$pdd/tmp/cloudflared-unpack/cloudflared" ] || die "Unpacking cloudflared failed."
    chmod 755 "$pdd/tmp/cloudflared-unpack/cloudflared"
    mv -f -- "$pdd/tmp/cloudflared-unpack/cloudflared" "$cf_bin"
    rm -rf -- "$pdd/tmp/cloudflared-unpack"
}

# Stops when something already answers on the port. Otherwise the tunnel would
# put that program on the internet: until copyparty gives up on the port, or
# for as long as partydrop runs when the two only overlap on IPv4 or IPv6.
check_port() {
    if "$venv_py" -c '
import socket, sys
for host in ("127.0.0.1", "::1"):
    try:
        socket.create_connection((host, int(sys.argv[1])), 1).close()
    except OSError:
        continue
    sys.exit(0)
sys.exit(1)' "$port"; then
        die "Port $port is already in use on this computer, maybe by another partydrop. Stop that program, or pick another port with -p."
    fi
}

# The URL exists as soon as Cloudflare hands it out, but it only works once
# cloudflared has connected. Wait up to 15 seconds for that, so the link works
# when it gets handed out; carry on with a note if it takes longer.
wait_registered() {
    reg_wait=0
    while [ "$reg_wait" -lt 15 ]; do
        log_text=$(cat -- "$cf_log")
        case $log_text in
            *"Registered tunnel connection"*) return 0 ;;
        esac
        kill -0 "$cf_pid" 2>/dev/null || break
        sleep 1
        reg_wait=$((reg_wait + 1))
    done
    warn "The tunnel URL is ready, but cloudflared hasn't connected to Cloudflare yet. The link may take a minute to start working."
}

start_tunnel() { # 0 with tunnel_url set, 1 after two failed attempts
    printf 'no-autoupdate: true\n' >"$pdd/cloudflared.yml"
    attempt=0
    while [ "$attempt" -lt 2 ]; do
        attempt=$((attempt + 1))
        : >"$cf_log"
        info "Starting Cloudflare tunnel (attempt $attempt of 2)..."
        "$cf_bin" tunnel --config "$pdd/cloudflared.yml" --no-autoupdate \
            --url "http://127.0.0.1:$port" >/dev/null 2>"$cf_log" &
        cf_pid=$!
        waited=0
        while [ "$waited" -lt 20 ]; do
            sleep 1
            waited=$((waited + 1))
            tunnel_url=$(LC_ALL=C sed -n 's|.*\(https://[a-z0-9-]*\.trycloudflare\.com\).*|\1|p' "$cf_log" |
                LC_ALL=C sed -e '/^https:\/\/api\./d' -e q)
            if [ -n "$tunnel_url" ]; then
                wait_registered
                return 0
            fi
            log_text=$(cat -- "$cf_log")
            case $log_text in
                *"status 429"*)
                    warn "Cloudflare is rate-limiting quick tunnels from this address. Waiting a few minutes before trying again usually fixes it."
                    break
                    ;;
                *"failed to request quick Tunnel"* | *"quick tunnel provisioning failed"*)
                    warn "Cloudflare refused the quick tunnel request."
                    break
                    ;;
            esac
            if ! kill -0 "$cf_pid" 2>/dev/null; then
                warn "cloudflared exited early."
                break
            fi
        done
        stop_tunnel
        if [ "$attempt" -lt 2 ]; then
            info "Retrying in 2 seconds..."
            sleep 2
        fi
    done
    warn "Could not start the Cloudflare tunnel. Last lines of pdd/cf.log:"
    show_cf_tail
    return 1
}

# Prints the last lines of cloudflared's log to stderr with its ERR level in
# red and WRN in yellow, so the reason a tunnel failed stands out. Same colours
# as partydrop for Android. Plain when stderr isn't a terminal.
show_cf_tail() {
    tail -n 5 -- "$cf_log" 2>/dev/null | while IFS= read -r line; do
        stamp=${line%% *}
        rest=${line#* }
        level=${rest%% *}
        case $level in
        ERR) colour=$c_err ;;
        WRN) colour=$c_warn ;;
        *) colour="" ;;
        esac
        if [ -n "$colour" ] && [ "$rest" != "$line" ]; then
            printf '%s %s%s%s%s\n' "$stamp" "$colour" "$level" "$c_eoff" "${rest#"$level"}"
        else
            printf '%s\n' "$line"
        fi
    done >&2
}

# --------------------------------------------------------------------------
# Config
# --------------------------------------------------------------------------
# The block between the markers must match copyparty.conf.in byte for byte.
# tools/check-template.sh enforces that.
conf_template() {
# >>> copyparty.conf.in
cat <<'PARTYDROP_CONF'
[global]
  p: @PORT@
  i: @BIND@
  crt-dir: ./crt
  dbpath: ./db
  hist: ./hist
  ses-db: ./ses.db
  shr-db: ./shares.db

  name: partydrop
  shr: shr
  gsel
  ui-filesz: 4
  snap-drop: 10080
  usernames
  @SITE_LINE@
  # Through a tunnel, uploads go in 1 MiB requests. Cloudflare holds each
  # request before passing it on, and copyparty's uploader gives up 9 seconds
  # after it has sent one, so when several uploads share the tunnel, bigger
  # requests time out and get retried. Set u2sz in custom.conf to override.
  @UPLOAD_LINE@

  rproxy: -1
  xff-hdr: cf-connecting-ip

  # Stop (exit code 112) if this copyparty version has a known security
  # advisory; the launcher then offers to update. Checked every 3 hours,
  # which is the minimum copyparty allows for this feed.
  vc-url: https://api.copyparty.eu/advisories
  vc-exit

[accounts]
  @USERNAME@: @PASSWORD@

[/]
  @SHARE@
  accs:
    A: @USERNAME@

@MASK_LINES@
% custom.conf
PARTYDROP_CONF
# <<< copyparty.conf.in
}

# Written once to pdd/custom.conf when it does not exist, then left alone.
# Must match custom.conf.in; tools/check-template.sh enforces that too.
custom_template() {
# >>> custom.conf.in
cat <<'PARTYDROP_CUSTOM'
# custom.conf: your own copyparty settings for partydrop
#
# partydrop rewrites copyparty.conf on every launch but never touches this
# file. copyparty.conf includes it at the very end, so whatever you put here
# is added on top of partydrop's own settings.
#
# Start every block with a section header: [global], [accounts], or a volume
# such as [/music]. Lines without one land in whatever section came last.
#
# You can add global options, accounts and volumes. You cannot take away what
# partydrop sets up (the shared folder at /, the hidden pdd folder). A global
# option partydrop already sets, such as name, takes the value from here,
# since this file comes later.
#
# Relative paths start from the pdd folder. Every option is listed in
# https://github.com/9001/copyparty/blob/hovudstraum/docs/example.conf
#
# Examples (remove the leading # to use one):
#
# [global]
#   e2dsa  # index the share so search works
#
# [accounts]
#   friend: some-long-password
#
# [/music]
#   /home/me/Music  # or C:\Users\me\Music on Windows
#   accs:
#     r: friend
PARTYDROP_CUSTOM
# <<< custom.conf.in
}

# Hides pdd/ and the launchers when they sit inside the shared folder. One
# masking volume per launcher that exists: a volume pointing at a file that
# does not exist would make copyparty create a folder by that name.
write_masks() {
    [ "$mask_on" -eq 1 ] || return 0
    printf '[/%spdd]\n  .\n\n' "$mask_prefix"
    done_names=" "
    for f in "$self_name" partydrop.sh partydrop.ps1; do
        case $done_names in
            *" $f "*) continue ;;
        esac
        if [ -f "$root/$f" ]; then
            printf '[/%s%s]\n  ../%s\n\n' "$mask_prefix" "$f" "$f"
            done_names="$done_names$f "
        fi
    done
}

write_config() {
    if [ ! -e "$pdd/custom.conf" ]; then
        custom_template >"$pdd/custom.conf"
    fi
    conf_out=$pdd/copyparty.conf
    conf_a=$(mktemp "$TMPDIR/pd-conf.XXXXXX")
    conf_b=$(mktemp "$TMPDIR/pd-conf.XXXXXX")
    conf_template | LC_ALL=C sed \
        -e "s|@PORT@|$port|g" \
        -e "s|@BIND@|$bind|g" \
        -e "s|@USERNAME@|$username|g" \
        -e "s|@PASSWORD@|$password|g" >"$conf_a"
    while IFS= read -r line; do
        case $line in
            *@SITE_LINE@*)
                indent=${line%%@SITE_LINE@*}
                if [ -n "$tunnel_url" ]; then
                    printf '%ssite: %s/\n' "$indent" "$tunnel_url"
                else
                    printf '%s# no tunnel\n' "$indent"
                fi
                ;;
            *@UPLOAD_LINE@*)
                indent=${line%%@UPLOAD_LINE@*}
                if [ -n "$tunnel_url" ]; then
                    printf '%su2sz: 1\n' "$indent"
                else
                    printf "%s# no tunnel: copyparty's default upload request size\n" "$indent"
                fi
                ;;
            *@SHARE@*)
                indent=${line%%@SHARE@*}
                # Relative to pdd/ for the script folder, as in 1.2.0.
                if [ "$share" = "$root" ]; then
                    printf '%s..\n' "$indent"
                else
                    printf '%s%s\n' "$indent" "$share"
                fi
                ;;
            @MASK_LINES@) write_masks ;;
            *) printf '%s\n' "$line" ;;
        esac
    done <"$conf_a" >"$conf_b"
    rm -f -- "$conf_a"
    mv -f -- "$conf_b" "$conf_out"
}

# Sets username and password from the [accounts] section of the last run's
# pdd/copyparty.conf. 1 when there is no file or no login in the form
# partydrop writes (letters, digits and _ for the name, alphanumeric password).
read_saved_login() {
    [ -f "$pdd/copyparty.conf" ] || return 1
    saved=$(LC_ALL=C sed -n '/^\[accounts\]/,/^\[\//p' "$pdd/copyparty.conf" |
        LC_ALL=C sed -n 's/^[[:space:]][[:space:]]*\([A-Za-z0-9_][A-Za-z0-9_]*\):[[:space:]]*\([A-Za-z0-9][A-Za-z0-9]*\)[[:space:]]*$/\1 \2/p' |
        LC_ALL=C sed -n 1p)
    [ -n "$saved" ] || return 1
    username=${saved%% *}
    password=${saved#* }
}

# copyparty exited 112: its version checker found a security advisory for this
# version (vc-url and vc-exit in the config). Offers to update and returns 0
# when there is a newer copyparty to restart with, 1 to stop.
handle_advisory_exit() {
    cp_old=$(version_get copyparty)
    printf '\n' >&2
    warn "copyparty stopped itself: ${cp_old:-this version} has a known security advisory (details in copyparty's output above, and at https://github.com/9001/copyparty/security/advisories)."
    if [ ! -t 0 ]; then
        warn "No terminal to ask on. Update copyparty by starting partydrop again without -o."
        return 1
    fi
    if ask_yes_no "Download the latest copyparty and restart it? [Y/n]" y; then
        # Saying yes is permission to go online, even if -o was given.
        was_offline=$offline
        offline=0
        ensure_copyparty
        cp_new=$(version_get copyparty)
        if [ "$cp_updated" -eq 0 ] || [ "$cp_new" = "$cp_old" ]; then
            offline=$was_offline
            warn "No newer copyparty than ${cp_old:-this one} could be downloaded. The fix may not be released yet; check the advisory and try again later."
            return 1
        fi
        ensure_venv
        offline=$was_offline
        info "Updated copyparty $cp_old to $cp_new. Restarting it with the same login and tunnel..."
        return 0
    fi
    if [ "$offline" -eq 1 ]; then
        warn "You started partydrop with -o, which skips update checks. Start it again without -o to get the fixed copyparty."
    else
        info "Start partydrop again later. It checks for a newer copyparty on every launch."
    fi
    return 1
}

tunnel_terms() {
    info "The tunnel is a Cloudflare quick tunnel. Starting one means agreeing to Cloudflare's terms: https://www.cloudflare.com/website-terms/"
}

# --------------------------------------------------------------------------
# Main
# --------------------------------------------------------------------------
check_self_update
find_python
ensure_copyparty
ensure_venv
check_port

if [ "$tunnel" = ask ]; then
    if [ -t 0 ]; then
        tunnel_terms
        if ask_yes_no "Launch Cloudflare Tunnel? [y/N]" n; then tunnel=yes; else tunnel=no; fi
    else
        tunnel=no
        info "No terminal to ask on, so no tunnel. Use -t to start one."
    fi
fi

if [ "$tunnel" = yes ]; then
    # Asked about it above already, unless -t skipped the question.
    if [ "$seen_t" -eq 1 ]; then tunnel_terms; fi
    ensure_cloudflared
    # Again, since the question or the download may have taken a while.
    check_port
    if ! start_tunnel; then
        if [ -t 0 ] && ask_yes_no "Tunnel failed. Run without it? [y/N]" n; then
            tunnel=no
        else
            die "Tunnel failed, stopping."
        fi
    fi
fi

reused=0
if [ "$reuse_login" -eq 1 ]; then
    if read_saved_login; then
        reused=1
    else
        warn "No saved login in pdd/copyparty.conf to reuse, so making a new one."
    fi
fi
if [ "$reused" -eq 0 ]; then
    # A random username as well as a random password, so a login attempt has
    # to guess both.
    user_suffix=$(random_string 6 'a-z0-9')
    [ "${#user_suffix}" -eq 6 ] || die "Could not generate a username."
    username=admin_$user_suffix
    password=$(random_string 20 'A-Za-z0-9')
    [ "${#password}" -eq 20 ] || die "Could not generate a password."
fi

if [ "$local_only" -eq 1 ]; then
    bind=127.0.0.1
    # copyparty exits if one of its addresses fails to bind, and ::1 fails on
    # hosts with IPv6 turned off. So only add it when it can be bound.
    if "$venv_py" -c 'import socket; socket.socket(socket.AF_INET6).bind(("::1", 0))' >/dev/null 2>&1; then
        bind=127.0.0.1,::1
    fi
else
    bind=::
fi
write_config

copied=0
if [ "$clipboard" -eq 1 ]; then
    login="User: $username
Pass: $password"
    if [ -n "$tunnel_url" ]; then
        login="URL:  $tunnel_url
$login"
    fi
    if copy_to_clipboard "$login"; then copied=1; fi
fi

printf '\n%s==================================================%s\n' "$c_bold" "$c_off"
if [ "$reused" -eq 1 ]; then
    printf '%s  partydrop %s (login reused from the last run)%s\n' "$c_bold" "$PD_VERSION" "$c_off"
else
    printf '%s  partydrop %s (session only)%s\n' "$c_bold" "$PD_VERSION" "$c_off"
fi
printf '%s  Sharing: %s%s\n' "$c_bold" "$share" "$c_off"
printf '%s  User:    %s%s%s\n' "$c_bold" "$c_ok" "$username" "$c_off"
printf '%s  Pass:    %s%s%s\n' "$c_bold" "$c_ok" "$password" "$c_off"
if [ -n "$tunnel_url" ]; then
    printf '%s  URL:     %s%s%s\n' "$c_bold" "$c_info" "$tunnel_url" "$c_off"
fi
if [ "$local_only" -eq 1 ]; then
    printf '%s  Local only: http://localhost:%s%s\n' "$c_bold" "$port" "$c_off"
fi
if [ "$copied" -eq 1 ]; then
    printf '%s  Login copied to the clipboard, ready to paste.%s\n' "$c_info" "$c_off"
fi
printf '%s==================================================%s\n\n' "$c_bold" "$c_off"

while :; do
    set +e
    "$venv_py" "$cp_bin" -c "$pdd/copyparty.conf"
    rc=$?
    set -e
    # 112 is copyparty's vc-exit: a security advisory covers this version.
    [ "$rc" -eq 112 ] || break
    handle_advisory_exit || break
done
exit "$rc"
