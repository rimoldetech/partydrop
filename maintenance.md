# Maintenance

A checklist for keeping partydrop working, meant to be run every couple of months. partydrop always pulls the latest copyparty and cloudflared, so most breakage comes from upstream changing a name, a flag or a log line. Each check below says what to look at and what to change if it moved.

## Prerequisites

- A Linux or macOS shell with `shellcheck`, `checkbashisms` (from `devscripts`) and Python 3
- A Windows machine or VM, for the PowerShell side
- The repo checked out

## The checklist

1. Run the workflows from the Actions tab, each with its "Run workflow" button. A green run of all four already covers most of the list below.
    - Lint: shellcheck, checkbashisms, PSScriptAnalyzer and the template check.
    - Smoke test: the real latest copyparty on Linux, macOS and Windows (PowerShell 5.1 and 7), including sharing another folder (`-d` / `-Path`), what stays hidden, what a visitor or another program can't do (replace the scripts, get Python to run an uploaded file, end up behind the tunnel), self-update against a fake GitHub, and the advisory stop.
    - Extended test: a real Cloudflare tunnel, `-r`, `-l` and `-o` on the same four. A Cloudflare 429 skips the tunnel part.
    - Distro test: `partydrop.sh` in plain openSUSE Tumbleweed, Fedora, Arch, Debian, Ubuntu (without `python3-venv`) and Alpine (BusyBox only, no Python) containers.
    - If one is red, the log says which step. Start there.

2. Check copyparty's config options still exist. Every option in `copyparty.conf.in` has to still be accepted: `p`, `i`, `crt-dir`, `dbpath`, `hist`, `ses-db`, `shr-db`, `name`, `shr`, `gsel`, `ui-filesz`, `snap-drop`, `usernames`, `site`, `u2sz`, `rproxy`, `xff-hdr`. `partydrop.ps1` also adds `xvol`, next to the lines that hide `pdd\`.
    - Run `python3 pdd/copyparty-sfx.py --help | grep -e '--snap-drop'` (and so on) against a fresh download, or skim the release notes since the last check for "renamed" and "removed".
    - If one changed, edit `copyparty.conf.in`, copy the change into the embedded templates in both launchers, and run `sh tools/check-template.sh`.
    - Also check the `% file` include syntax still works, since that's how `copyparty.conf` pulls in `custom.conf`: `grep -n 'startswith("% ")' copyparty/authsrv.py` in the copyparty repo.
    - And that the example config `custom.conf.in` links to, `docs/example.conf`, is still there.
    - And that copyparty still reads a config line the way `conf_safe` (sh) and `Test-ConfigSafe` (PowerShell) assume when they check a `-d` / `-Path` folder: a comment starts at two spaces and a `#` (`grep -n 'split("  #")' copyparty/authsrv.py`), and `${` in a volume path is a placeholder (`grep -n '_map_volume_idp' copyparty/authsrv.py`). If copyparty changes either, change both functions to match.

2.5. Check copyparty's version checker still works the way both launchers expect:
    - `--vc-url` and `--vc-exit` still exist, and `--vc-exit` still exits with code 112 (`grep -n '112' copyparty/svchub.py` in the copyparty repo). Both launchers treat 112 as "a security advisory covers this version".
    - The 3-hour minimum for `api.copyparty.eu` (`grep -n 'vc-age too low' copyparty/svchub.py`). If it changed, update the comment in `copyparty.conf.in` and the README.
    - `copyparty.exe` still waits for Enter after a non-zero exit (`confirm()` in `scripts/pyinstaller/loader.py`). The README mentions it.
    - Whether Windows still loses the 112. As of copyparty 1.20.29, `--sig-thr` is forced on for Windows, so `shutdown()` and its `sys.exit(112)` run on a side thread and the process exits 0. `partydrop.ps1` works around it with `Test-AdvisoryHit`, which re-checks `pdd\state\copyparty\vuln_advisory.json` the way `check_ver()` in `copyparty/svchub.py` does. If copyparty fixes the bug, the workaround is harmless and can stay. If the cache file's name or format changes, update `Test-AdvisoryHit` to match.
    - To try the whole flow, put `vc-url: https://api.copyparty.eu/advisories-test` under `[global]` in `pdd/custom.conf` and launch.

2.6. Check `copyparty-sfx.py` still honors `PRTY_XD` for where it unpacks (`grep -n PRTY_XD scripts/sfx.py` in the copyparty repo). Without it, the sfx unpacks to `~/.cache`. The smoke test checks both places.

3. Check copyparty still honors `XDG_CONFIG_HOME` first on every OS, since that's what keeps its state in `pdd/state`.
    - In the copyparty repo: `grep -n 'XDG_CONFIG_HOME' copyparty/__main__.py`. The check should still come before the `win32` and `darwin` branches.
    - The smoke test's "State stayed inside pdd" step catches this too.

4. Check copyparty's release assets are still named `copyparty.exe` and `copyparty-sfx.py`, and that the API still lists a `digest` for them:
    - `curl -s https://api.github.com/repos/9001/copyparty/releases/latest | grep -e '"name"' -e '"digest"'`

5. Check cloudflared:
    - Asset names: `cloudflared-windows-amd64.exe`, `cloudflared-linux-amd64`, `-arm64`, `-armhf`, `-arm`, `-386`, `cloudflared-darwin-amd64.tgz`, `-arm64.tgz`. Same `curl` as above, against `cloudflare/cloudflared`.
    - The quick tunnel still prints its URL as `https://<words>.trycloudflare.com`, still logs `Registered tunnel connection` once it's connected, and failures still contain `failed to request quick Tunnel` or `quick tunnel provisioning failed` (with `status 429` when rate-limited). Run `cloudflared tunnel --url http://localhost:1` by hand and read stderr. Both launchers match on those strings.
    - The Extended test workflow (Actions, Extended test, Run workflow) runs a real tunnel on every OS. A 429 there means Cloudflare is rate-limiting GitHub's runners; the test marks the tunnel checks skipped rather than failed.
    - `--no-autoupdate` and `--config` still exist: `cloudflared tunnel --help`.

6. Check python-build-standalone:
    - Asset names still look like `cpython-3.13.<patch>+<tag>-<triple>-install_only_stripped.tar.gz`.
    - Whether to move `PY_SERIES` in `partydrop.sh` to a newer Python. Move it once a new minor version is out and the Distro test workflow shows Pillow installing on it (its Ubuntu and Alpine jobs use the standalone build, the Alpine one on musl). That workflow is the check, not the calendar.
    - Pillow's minimum Python. If Pillow drops 3.10, raise the `(3, 10)` floor in `py_usable` to match, since an older Python would otherwise get an old Pillow.

7. Check `actions/checkout` in both workflows is still on the current major version.

8. Update the version: bump `PD_VERSION` in `partydrop.sh` and `$PdVersion` in `partydrop.ps1` (keep them the same), and add an entry to `CHANGELOG.md`.

## Forcing a refresh

partydrop never updates the standalone Python on its own; it only replaces it when the venv breaks. To force a fresh one:

1. Delete `pdd/python` and `pdd/venv`.
2. Run partydrop. It downloads the current build and rebuilds the venv.

To force copyparty or cloudflared to download again, delete its line from `pdd/versions.txt` (or delete the binary).

## Linting locally

1. `shellcheck -s sh partydrop.sh tools/check-template.sh`
2. `checkbashisms partydrop.sh tools/check-template.sh`
3. `sh tools/check-template.sh`, since each template (`copyparty.conf.in` and `custom.conf.in`) lives in three places and this is what keeps them identical.
4. On Windows: `Install-Module PSScriptAnalyzer -Scope CurrentUser`, then `Invoke-ScriptAnalyzer -Path .\partydrop.ps1 -Severity Warning, Error`.

All four should come back clean. The Lint workflow runs the same thing on every push.

## Testing without GitHub

`PARTYDROP_API_BASE` points the release checks at any server that answers `/repos/<owner>/<repo>/releases/latest` with GitHub-shaped JSON. Downloads come from each asset's `browser_download_url`, so that server can hand out its own files too. That makes it easy to test the update, digest-mismatch and offline paths:

1. Make a folder with `repos/9001/copyparty/releases/latest` (a JSON file) and the files it points to. For partydrop's own update, add `repos/rimoldetech/partydrop/releases/latest` with a `partydrop.sh` or `partydrop.ps1` asset, and a copy of the script with its version line changed to match the tag.
2. Serve it: `python3 tools/fake_github_api.py FOLDER 8765`. It sends `releases/latest` as JSON, which PowerShell needs; `python3 -m http.server` works for `partydrop.sh` alone.
3. Run `PARTYDROP_API_BASE=http://127.0.0.1:8765 sh partydrop.sh -T` (or set `$env:PARTYDROP_API_BASE` and run `partydrop.ps1 -NoTunnel`).

Change the `tag_name` to test an update, or the `digest` to test a mismatch. The smoke test does exactly this for self-update; its "Self-update against a fake GitHub" steps are a working example.

## Releasing

The Release workflow does the packaging and the notes. You create the release, it fills it in.

1. Bump `PD_VERSION` in `partydrop.sh` and `$PdVersion` in `partydrop.ps1` to the new version.
2. Add the entry to `CHANGELOG.md`, right under `[Unreleased]`, headed `## [1.2.0] - 2027-01-15`, and move what's under `[Unreleased]` into it. The workflow finds the entry by that version number. Then update the links at the bottom of the file: a new line for the version, and `[Unreleased]` comparing against it.
3. Commit and push.
4. On GitHub, create and publish the release with a new tag, `v1.2.0` (or `1.2.0`, either works). Leave the title and notes empty, since the workflow overwrites both.
5. Actions, Release, Run workflow, and give it the tag.
6. Check the release: it should be titled `partydrop 1.2.0`, have the `CHANGELOG.md` entry as its notes with a "Full changelog" link to the previous version, and have `partydrop-1.2.0.zip`, `partydrop.sh` and `partydrop.ps1` attached.

The workflow stops before touching anything if the release doesn't exist, if either script's version doesn't match the tag, if `CHANGELOG.md` has no entry for it, if the release's pre-release box doesn't match the tag, or if the embedded templates have drifted. Running it again on the same tag replaces the zip, the scripts and the notes, so a fix is just a re-run. For 2.0.2 and older, which had `changes.md`, pick the tag itself under "Use workflow from" too.

The loose scripts keep the same names every release, on purpose: `releases/latest/download/partydrop.sh` and `.ps1` always resolve to the newest final release, and the README points people there. GitHub's "latest" skips pre-releases, so a release candidate never lands there.

Self-update depends on those loose scripts too. Every copy of partydrop out there looks for an asset named exactly `partydrop.sh` or `partydrop.ps1` on the latest release, checks it against the SHA256 GitHub lists for it, and only installs it if its `PD_VERSION=` / `$PdVersion = '...'` line matches the tag. So don't rename the loose scripts, don't change the form of those version lines, and don't publish a final release without the Release workflow having attached the scripts. A final release with no scripts attached gets a "has no partydrop.sh attached" warning on every launch until they're there.

### Release candidates

A tag with a suffix, like `v1.2.0-rc1`, is a pre-release of 1.2.0. The scripts and `CHANGELOG.md` in the repo say 1.2.0 the whole way through. The workflow stamps the full version into the copies of the scripts it attaches to the release, zipped and loose, so a tester's banner and `-h` say `partydrop 1.2.0-rc1`. The repo is never touched, so nothing needs changing between the candidates and the final release.

1. Do steps 1 to 3 above as if for 1.2.0.
2. Create the release with the tag `v1.2.0-rc1`, and tick "Set as a pre-release".
3. Run the Release workflow with `v1.2.0-rc1`.
4. The release comes out titled `partydrop 1.2.0-rc1`, with `partydrop-1.2.0-rc1.zip`, a line at the top saying it's a pre-release, the 1.2.0 entry from `CHANGELOG.md` as it stands, and a "Full changelog" link to the previous tag (1.1.0 for rc1, rc1 for rc2, and so on).

Fixes between candidates go into the same 1.2.0 entry in `CHANGELOG.md`: edit it as things change, rather than adding one entry per candidate. The changelog then describes 1.2.0 as it finally shipped. Update the date in its header when the final release goes out.

For the final release, tag `v1.2.0` without the pre-release box. Its "Full changelog" link skips the candidates and compares against 1.1.0, so it shows everything in 1.2.0.

Now partydrop is checked against current upstream, linted, and ready for the next couple of months.
