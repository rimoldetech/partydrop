# Changes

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
