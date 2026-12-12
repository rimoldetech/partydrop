# Changes

2026.12.11 - 1.2.0, login on the clipboard, reusable login, custom settings, advisory check

* The login (`URL:` with the tunnel, `User:`, `Pass:`) is copied to the clipboard at startup, and the box says when it worked
* Windows: Set-Clipboard, falling back to clip.exe
* Linux and macOS: pbcopy, wl-copy, xclip or xsel, whichever is there; skipped quietly when there's no desktop session
* New flag to turn it off: `-NoClipboard` / `-n`
* New flag to keep the last run's login: `-ReuseLogin` / `-r`. Only the username and password carry over; the rest of the config, including the tunnel URL, is still rewritten every launch. Falls back to a new login, with a warning, when there's none to reuse
* New `cpp/custom.conf` for your own copyparty settings. partydrop creates it once with an explanatory header and examples, never overwrites it, and `copyparty.conf` includes it at the end (`% custom.conf`)
* The header lives in the repo as `custom.conf.in`, and `tools/check-template.sh` now checks both templates in both launchers
* copyparty's version checker is on: `vc-url: https://api.copyparty.eu/advisories` and `vc-exit`, checked every 3 hours (the minimum copyparty allows for that feed). copyparty stops with exit code 112 if a security advisory covers the running version
* On Windows, copyparty exits 0 instead of 112 when it stops for an advisory (a copyparty bug: the exit happens on a side thread), so partydrop.ps1 also checks the advisory copyparty cached in `cpp\state\copyparty\vuln_advisory.json` when copyparty stops by itself
* When copyparty stops that way, partydrop asks whether to download the latest copyparty and restart it with the same login and tunnel, even under `-o` / `-Offline`. No newer version, no terminal, or a no answer stops partydrop, with a reminder to drop `-o` / `-Offline` if it was given
* Linux and macOS: copyparty-sfx.py had started unpacking to `~/.cache` instead of the temp folder, outside `cpp/`. `PRTY_XD` now points it at `cpp/tmp`
* Tunnel: the URL is shown once cloudflared has actually connected (up to 15 seconds, then shown anyway with a note), so the link works when you hand it out. Cloudflare's newer refusal message and its 429 rate limit are recognised, with a plain explanation for the rate limit
* Linux and macOS: downloads try every downloader that's installed (wget, then curl) instead of only the first, and a failure now says what went wrong (a write error into `cpp/tmp`, DNS, a server error, TLS) instead of always "could not reach the GitHub API". Found on openSUSE Tumbleweed, where curl couldn't write into a folder under `~/bin`
* Standalone Python moved from 3.13 to 3.15
* Both launchers say, with a link, that starting a Cloudflare tunnel means agreeing to Cloudflare's terms: before the tunnel question, when `-t` / `-Tunnel` skips it, and in the help
* README: new Cloudflare Tunnel section (terms, no uptime guarantee, rate limits), a note on extra accounts and copyparty's case-insensitive filesystem warning, and a License, credits and trademarks section crediting copyparty and making clear partydrop isn't affiliated with Cloudflare or copyparty
* Release workflow accepts pre-release tags like `v1.2.0-rc1`: notes come from the 1.2.0 entry, the GitHub release has to be marked as a pre-release, and the attached scripts have the full version stamped in, so their banner says 1.2.0-rc1
* README: flags table headed by script and OS, with an example for each, and a warning that `-T` means `-Tunnel` in PowerShell

Reasons for changes: copying the login out of the console was a pain, handing the same people a new login every launch got old, any change made to copyparty.conf was lost on the next launch, and a session left running could keep serving a copyparty with a known vulnerability. Selecting text in the classic Windows console pauses copyparty until the selection ends, and a double-click only grabs part of a tunnel URL.

2026.12.08 - 1.1.0, random username

* The login is now `admin_` plus six random lowercase letters or digits, generated every launch alongside the password, matching the last version of Launch-Cpp.ps1
* Both come from a cryptographic RNG with no bias toward any character (the old script used Get-Random for the username)
* `@USERNAME@` placeholder added to `copyparty.conf.in`, used for the account and for the root volume's access line
* The startup box prints the username next to the password
* Release workflow also attaches `partydrop.sh` and `partydrop.ps1` on their own, next to the zip, so the newest script is always at `releases/latest/download/`
* Release zip trimmed to the basics: both scripts, README, changes, LICENSE. `copyparty.conf.in` is no longer in it, since both launchers carry the config already
* README: new "Getting it" section with one-line downloads for each OS

Reasons for changes: 1.0.0 was built from an older copy of Launch-Cpp.ps1 that predates the random username, so it went back to a plain `admin`. With copyparty's `usernames` option on, a login has to match both, so a leaked or guessed password alone gets nowhere.

2026.12.07 - 1.0.0, initial release (rewrite of Launch-Cpp.ps1)

* New POSIX sh launcher, `partydrop.sh`, for Linux and macOS, with the same behavior as the PowerShell one
* `Launch-Cpp.ps1` renamed to `partydrop.ps1`, runs on Windows PowerShell 5.1 and PowerShell 7
* copyparty UI name changed from "Transfer Station" to "partydrop"
* One config template, `copyparty.conf.in`, embedded in both launchers and kept in sync by `tools/check-template.sh`
* Release checks on every launch, with downloads skipped when `cpp/versions.txt` already has the latest tag
* Every download verified against the SHA256 GitHub publishes for it, and downloaded to a `.part` file first. Hashing uses .NET on Windows, since Get-FileHash is missing when Windows PowerShell is started from PowerShell 7
* copyparty state moved from `cpp\APPDATA` to `cpp/state`, through `XDG_CONFIG_HOME`
* Temp folders pointed into `cpp/tmp`, so copyparty's unpacked runtime never lands in the system temp folder
* Environment variables restored when the PowerShell launcher exits
* Password generated with a cryptographic RNG, alphanumeric only, from fixed-size reads of /dev/urandom (an endless `tr` stream hung on macOS when SIGPIPE was ignored)
* Linux and macOS: system Python 3.10+ when usable, otherwise a standalone Python in `cpp/python`; Pillow and mutagen in `cpp/venv`
* New flags: tunnel yes/no, local only, port, offline, help
* Tunnel: stops waiting as soon as cloudflared exits, ignores `api.trycloudflare.com` when looking for the URL, runs with `--no-autoupdate` and its own config file, and asks before running without it
* Launcher scripts hidden from the web UI, only when they exist
* Config written as UTF-8 without a BOM
* Removed the ACL step
* Optional `PARTYDROP_GITHUB_TOKEN` for the GitHub API rate limit
* Lint, smoke test and release workflows, MIT license

Reasons for changes: the old script only ran on Windows, could write outside its folder (APPDATA ignored when `XDG_CONFIG_HOME` was set, PyInstaller unpacking into `%TEMP%`), broke on PowerShell 7, trusted half-finished downloads, and failed on exFAT drives because of the ACL step.
