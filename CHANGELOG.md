# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased]

## [2.0.3] - 2026-12-27

Update if you've ever given the login to someone you don't fully trust. If you have, compare your copy of the script with a fresh download first.

### Changed

- partydrop checks that the port is free before it starts anything, and stops with a message when it isn't, since the old error was a long copyparty traceback.
- Windows: `partydrop.ps1` can't be edited, moved or deleted while it's sharing the folder it sits in, since that's what keeps visitors from replacing it.
- Windows: links and junctions in the shared folder that lead out of it no longer work when the script sits inside that folder, since copyparty now goes by where a file really is.
- macOS: `pdd/cloudflared.tgz` is kept, since that's the file GitHub's SHA256 is for.
- The changelog is `CHANGELOG.md` instead of `changes.md`, in the repo and in the release zip. It uses the Keep a Changelog format, since that sorts changes by kind and links each version to its code.

### Fixed

- macOS: `-d` works with a folder typed in other letter case than its own, like `-d ~/downloads` for `Downloads`. copyparty checks the letter case and gave a 404 for everything in it.

### Security

- Linux and macOS: someone with the login could upload a Python file that ran on your computer the next time you started partydrop, since Python looks for its modules in the current folder first. partydrop now works from `pdd/`.
- Windows: someone with the login could replace `partydrop.ps1` through the short name Windows gives it, and their version ran at the next start. The script is now held open while copyparty runs, so nothing can replace it.
- `pdd/` is hidden however the shared folder is spelled, since `-d` in other letter case (macOS), or `-Path` through a junction, a `subst` drive or a network path (Windows), left it open to anyone with the login.
- Linux and macOS: only your own account can open `pdd/`, since another account on the same computer could read copyparty's `ses.db` in it and use the share without the password.
- The tunnel can't end up at another program that already has the port, since that put the other program on the internet, usually for a few seconds but sometimes for the whole session.
- copyparty and cloudflared are checked against GitHub's SHA256 on every start, not only when downloaded, since a changed file kept running until the next release. A changed one is deleted and downloaded again.
- Files GitHub lists no SHA256 for are refused, partydrop's own updates included, since there's nothing to check them against. Before, they were used with a warning.

## [2.0.2] - 2026-12-15

### Added

- New `@UPLOAD_LINE@` placeholder in `copyparty.conf.in`, for the upload request size below. `u2sz` in `pdd/custom.conf` still overrides it.

### Fixed

- With the tunnel on, copyparty uploads in 1 MiB requests (`u2sz: 1`), since uploads through the tunnel failed with six at once, on Windows and on Android, while the LAN never did. Cloudflare holds each upload request before passing it down the tunnel, and copyparty's uploader gives up 9 seconds after sending one, so several uploads at once kept timing out and retrying. 1 MiB requests fixed it in testing. Without the tunnel, copyparty's usual request size.

## [2.0.1] - 2026-12-13

### Added

- When the tunnel can't start, the last lines of `pdd/cf.log` show cloudflared's ERR level in red and WRN in yellow, so the reason stands out. They match the colours partydrop for Android uses for cloudflared's lines. Plain when the output isn't a terminal, as with the rest of partydrop's colours.
- README points to partydrop for Android (rimoldetech/partydrop-droid), to let people know the app exists.

## [2.0.0] - 2026-12-11

### Added

- New flag to share a folder other than the script's: `-d DIR` / `-Path DIR`. The script and `pdd/` stay put, and the folder goes into copyparty.conf as a full path. Without the flag, partydrop shares the script's folder exactly as before. Having `pdd/`, with the login in it, inside the shared folder was the one weak spot left, since copyparty can't fully hide a nested folder on a case-insensitive filesystem.
- `-d` / `-Path` refuses `pdd/` and anything inside it, anything that isn't a folder, and paths copyparty can't read back from its config: "  #" (a comment to copyparty), `${` (a placeholder to copyparty) or trailing whitespace.
- partydrop checks its own latest release on every launch, the same way it checks copyparty and cloudflared, and asks "Update partydrop.sh now? [Y/n]" when there's a newer one, with a link to what changed. Before, the only way to know about a new partydrop was to go and look. Pre-releases are never offered, and a release candidate is offered its final release.
- New flag to update without asking: `-u` / `-Update`. With no terminal and no `-u` / `-Update`, partydrop says an update is out and carries on. `-o` / `-Offline` skips the check and can't be combined with `-u` / `-Update`.
- The update is checked against GitHub's SHA256 and the version inside the file is checked against the release tag. The old script is kept as `pdd/partydrop.sh.old` or `pdd/partydrop.ps1.old`, and the new one starts right away with the same flags (`-d` / `-Path` as a full path). Any failure leaves the script as it was.
- Updating on Linux and macOS: the new script is written next to the old one and moved over it, so the running shell keeps reading the old file, then started with `exec`. On Windows, the script is overwritten in place (PowerShell reads it whole before running it) and run again in the same session, so the execution policy it started under carries over.
- Smoke test: `-d` / `-Path` to a folder outside (with a space in its name), to the parent, and the refusals, checking that `pdd/copyparty.conf` and the launchers are never served, even to the admin login. Self-update against a fake GitHub on all three OSes: no terminal, a checksum mismatch, and a real update that keeps `-d` / `-Path` and `-r` / `-ReuseLogin` across the restart.
- New `tools/fake_github_api.py`, which serves a folder as a stand-in for the GitHub API (as JSON, which PowerShell needs) for the smoke test and for testing by hand.
- README: sections on sharing a folder elsewhere and on updating partydrop, both new flags in the table, and a note that `-P` is ambiguous in PowerShell now.

### Changed

- Breaking: partydrop's own folder is now `pdd/` instead of `cpp/`, since `cpp` was left over from Launch-Cpp. It goes with the partydrop name, and it's short so tab completion goes straight to the script. An existing `cpp/` isn't moved or hidden: rename it to `pdd` or delete it before the first launch, or it's shared like any other folder. The README has an "Upgrading from partydrop 1.x" section.
- `pdd/` and the launchers are only hidden when they sit inside the shared folder, at their place in it (`[/pdd]` by default, `[/sub/folder/pdd]` when the share is a parent). Sharing a folder elsewhere leaves them out entirely, so there are no nested volumes and no casefold warning from copyparty on Windows and macOS.
- The `[/cpp]` volume (now `[/pdd]`) moved from `copyparty.conf.in` into the generated mask lines, and the root volume's path is a new `@SHARE@` placeholder (`..`, as before, for the script's folder).

## [1.2.0] - 2026-12-11

### Added

- The login (`URL:` with the tunnel, `User:`, `Pass:`) is copied to the clipboard at startup, and the box says when it worked, since copying it out of the console was a pain. Selecting text in the classic Windows console pauses copyparty until the selection ends, and a double-click only grabs part of a tunnel URL.
- Clipboard on Windows: Set-Clipboard, falling back to clip.exe. On Linux and macOS: pbcopy, wl-copy, xclip or xsel, whichever is there; skipped quietly when there's no desktop session.
- New flag to turn the clipboard copy off: `-NoClipboard` / `-n`.
- New flag to keep the last run's login: `-ReuseLogin` / `-r`, since handing the same people a new login every launch got old. Only the username and password carry over; the rest of the config, including the tunnel URL, is still rewritten every launch. Falls back to a new login, with a warning, when there's none to reuse.
- New `cpp/custom.conf` for your own copyparty settings, since any change made to copyparty.conf was lost on the next launch. partydrop creates it once with an explanatory header and examples, never overwrites it, and `copyparty.conf` includes it at the end (`% custom.conf`).
- The header for `custom.conf` lives in the repo as `custom.conf.in`, and `tools/check-template.sh` now checks both templates in both launchers.
- copyparty's version checker is on: `vc-url: https://api.copyparty.eu/advisories` and `vc-exit`, checked every 3 hours (the minimum copyparty allows for that feed), since a session left running could keep serving a copyparty with a known vulnerability. copyparty stops with exit code 112 if a security advisory covers the running version.
- On Windows, copyparty exits 0 instead of 112 when it stops for an advisory (a copyparty bug: the exit happens on a side thread), so partydrop.ps1 also checks the advisory copyparty cached in `cpp\state\copyparty\vuln_advisory.json` when copyparty stops by itself.
- When copyparty stops for an advisory, partydrop asks whether to download the latest copyparty and restart it with the same login and tunnel, even under `-o` / `-Offline`. No newer version, no terminal, or a no answer stops partydrop, with a reminder to drop `-o` / `-Offline` if it was given.
- Both launchers say, with a link, that starting a Cloudflare tunnel means agreeing to Cloudflare's terms: before the tunnel question, when `-t` / `-Tunnel` skips it, and in the help.
- README: new Cloudflare Tunnel section (terms, no uptime guarantee, rate limits), a note on extra accounts and copyparty's case-insensitive filesystem warning, and a License, credits and trademarks section crediting copyparty and making clear partydrop isn't affiliated with Cloudflare or copyparty.
- Release workflow accepts pre-release tags like `v1.2.0-rc1`: notes come from the 1.2.0 entry, the GitHub release has to be marked as a pre-release, and the attached scripts have the full version stamped in, so their banner says 1.2.0-rc1.

### Changed

- The tunnel URL is shown once cloudflared has actually connected (up to 15 seconds, then shown anyway with a note), so the link works when you hand it out.
- Cloudflare's newer refusal message and its 429 rate limit are recognised, with a plain explanation for the rate limit.
- Standalone Python moved from 3.13 to 3.15.
- README: flags table headed by script and OS, with an example for each, and a warning that `-T` means `-Tunnel` in PowerShell.

### Fixed

- Linux and macOS: copyparty-sfx.py had started unpacking to `~/.cache` instead of the temp folder, outside `cpp/`. `PRTY_XD` now points it at `cpp/tmp`.
- Linux and macOS: downloads try every downloader that's installed (wget, then curl) instead of only the first, and a failure now says what went wrong (a write error into `cpp/tmp`, DNS, a server error, TLS) instead of always "could not reach the GitHub API". Found on openSUSE Tumbleweed, where curl couldn't write into a folder under `~/bin`.

## [1.1.0] - 2026-12-08

### Added

- `@USERNAME@` placeholder in `copyparty.conf.in`, used for the account and for the root volume's access line.
- The startup box prints the username next to the password.
- Release workflow also attaches `partydrop.sh` and `partydrop.ps1` on their own, next to the zip, so the newest script is always at `releases/latest/download/`.
- README: new "Getting it" section with one-line downloads for each OS.

### Changed

- The login is now `admin_` plus six random lowercase letters or digits, generated every launch alongside the password, matching the last version of Launch-Cpp.ps1. 1.0.0 was built from an older copy of Launch-Cpp.ps1 that predates the random username, so it went back to a plain `admin`. With copyparty's `usernames` option on, a login has to match both, so a leaked or guessed password alone gets nowhere.
- Both the username and the password come from a cryptographic RNG with no bias toward any character (the old script used Get-Random for the username).
- Release zip trimmed to the basics: both scripts, README, changes, LICENSE. `copyparty.conf.in` is no longer in it, since both launchers carry the config already.

## [1.0.0] - 2026-12-07

Initial release, a rewrite of Launch-Cpp.ps1.

### Added

- New POSIX sh launcher, `partydrop.sh`, for Linux and macOS, with the same behavior as the PowerShell one, since the old script only ran on Windows.
- One config template, `copyparty.conf.in`, embedded in both launchers and kept in sync by `tools/check-template.sh`.
- Release checks on every launch, with downloads skipped when `cpp/versions.txt` already has the latest tag.
- Linux and macOS: system Python 3.10+ when usable, otherwise a standalone Python in `cpp/python`; Pillow and mutagen in `cpp/venv`.
- New flags: tunnel yes/no, local only, port, offline, help.
- Launcher scripts hidden from the web UI, only when they exist.
- Optional `PARTYDROP_GITHUB_TOKEN` for the GitHub API rate limit.
- Lint, smoke test and release workflows, MIT license.

### Changed

- `Launch-Cpp.ps1` renamed to `partydrop.ps1`, runs on Windows PowerShell 5.1 and PowerShell 7, since the old script broke on PowerShell 7.
- copyparty UI name changed from "Transfer Station" to "partydrop".
- Tunnel: stops waiting as soon as cloudflared exits, ignores `api.trycloudflare.com` when looking for the URL, runs with `--no-autoupdate` and its own config file, and asks before running without it.
- Config written as UTF-8 without a BOM.
- Password generated with a cryptographic RNG, alphanumeric only, from fixed-size reads of /dev/urandom (an endless `tr` stream hung on macOS when SIGPIPE was ignored).

### Removed

- The ACL step, since it made the old script fail on exFAT drives.

### Fixed

- Every download verified against the SHA256 GitHub publishes for it, and downloaded to a `.part` file first, since the old script trusted half-finished downloads. Hashing uses .NET on Windows, since Get-FileHash is missing when Windows PowerShell is started from PowerShell 7.
- copyparty state moved from `cpp\APPDATA` to `cpp/state`, through `XDG_CONFIG_HOME`, since the old script could write outside its folder (APPDATA is ignored when `XDG_CONFIG_HOME` is set).
- Temp folders pointed into `cpp/tmp`, so copyparty's unpacked runtime never lands in the system temp folder. PyInstaller used to unpack into `%TEMP%`.
- Environment variables restored when the PowerShell launcher exits.

[Unreleased]: https://github.com/rimoldetech/partydrop/compare/v2.0.3...HEAD
[2.0.3]: https://github.com/rimoldetech/partydrop/compare/v2.0.2...v2.0.3
[2.0.2]: https://github.com/rimoldetech/partydrop/compare/v2.0.1...v2.0.2
[2.0.1]: https://github.com/rimoldetech/partydrop/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/rimoldetech/partydrop/compare/v1.2.0...v2.0.0
[1.2.0]: https://github.com/rimoldetech/partydrop/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/rimoldetech/partydrop/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/rimoldetech/partydrop/releases/tag/v1.0.0
