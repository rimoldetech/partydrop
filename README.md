# partydrop

partydrop shares the folder it sits in (or one you point it at) using [copyparty](https://github.com/9001/copyparty), over your LAN and optionally over the internet through a Cloudflare quick tunnel, for when you need to move some files between machines or people right now.

Drop the script in a folder, run it, move your files, hit Ctrl+C. That's the whole lifecycle.

On Android? [partydrop for Android](https://github.com/rimoldetech/partydrop-droid) is a native app with the same options as these scripts. 

## Not for permanent deployments

partydrop is a launch-it-when-you-need-it tool. Every launch makes a new login, the tunnel URL changes every time, and nothing about it is built to run unattended for weeks. If you want an always-on file server, install copyparty properly using [its own docs](https://github.com/9001/copyparty#quickstart) and put it behind a real reverse proxy.

## What it does

- Downloads copyparty and cloudflared into a `pdd/` folder next to the script, checks for new releases on every launch, and verifies each download against the SHA256 GitHub publishes for it. copyparty and cloudflared are checked again on every start, so a changed file gets replaced, not run.
- Generates a fresh login every launch: a username of `admin_` plus six random lowercase letters or digits, and a 20-character password. copyparty's `usernames` option is on, so a login has to match both.
- Shares the script's folder (and everything under it) with that login, or another folder you point it at with `-d` / `-Path`. The `pdd/` folder and the launcher scripts themselves are hidden from the web UI.
- Optionally starts a Cloudflare quick tunnel, so people outside your network get a `https://something.trycloudflare.com` link. No Cloudflare account needed, but Cloudflare's terms apply (see [Cloudflare Tunnel](#cloudflare-tunnel)).
- Keeps everything copyparty, cloudflared, Python and pip write inside `pdd/`. Nothing lands in your AppData, `~/.config`, `~/Library` or temp folders.
- Checks for a new partydrop on every launch and offers to update itself (see [Updating partydrop](#updating-partydrop)).

## WARNING

Whoever has the login can read, upload, move and delete anything in the shared folder. With the tunnel on, the login page is on the public internet.

DON'T SHARE YOUR HOME FOLDER, YOUR DESKTOP, OR ANY FOLDER YOU WOULDN'T HAND TO A STRANGER. Make a dedicated folder for the transfer and put the script in there, or keep the script wherever you like and point it at that folder with `-d` / `-Path`.

## Prerequisites

Windows:

- Windows 10 or 11, 64-bit (ARM64 works through x64 emulation)
- Windows PowerShell 5.1, which ships with Windows, or PowerShell 7

Linux and macOS:

- Any POSIX `sh`. Bash, dash, zsh-as-sh and BusyBox all work.
- `wget` or `curl`. partydrop uses wget when it's there and falls back to curl, and the other way round if the first one fails.
- `sha256sum`, `shasum` or `openssl` (macOS has `shasum` and `openssl` already)
- `tar` and `gzip`
- Python 3.10 or newer is used if you have it. If you don't, partydrop downloads a standalone Python into `pdd/python`, so this one is optional.
- For the clipboard copy: `pbcopy` (built into macOS), or `wl-copy`, `xclip` or `xsel` on a Linux desktop. Also optional; without one, copy the login from the box.

Both:

- Internet access to GitHub on the first run. After that, `-o` / `-Offline` runs with what's already downloaded.

## Getting it

Every release has `partydrop.ps1` and `partydrop.sh` attached on their own, plus a `partydrop-<version>.zip` with both scripts, the README, the changelog and the license. Grab the script for your system; that's all partydrop needs. The zip is for reading, and don't run partydrop from inside its folder, since it would share the docs along with your files.

The newest script is always at the same address:

- Linux and macOS: `curl -LO https://github.com/rimoldetech/partydrop/releases/latest/download/partydrop.sh` (or `wget` the same URL)
- Windows: `Invoke-WebRequest https://github.com/rimoldetech/partydrop/releases/latest/download/partydrop.ps1 -OutFile partydrop.ps1`

Run those from inside the folder you're going to share, and the script lands where it needs to be. Or keep it anywhere and use `-d` / `-Path` (see [Sharing a folder somewhere else](#sharing-a-folder-somewhere-else)).

## Windows

1. Make a folder for the transfer, like `C:\Transfer`.
2. Put `partydrop.ps1` in it.
3. Open PowerShell in that folder (right-click inside it in Explorer, "Open in Terminal", or whichever way you prefer).
4. Run `powershell -ExecutionPolicy Bypass -File .\partydrop.ps1`, since Windows blocks downloaded scripts by default.
    - Or run `Unblock-File .\partydrop.ps1` once, and from then on just `.\partydrop.ps1`.
5. Answer `y` or `n` when it asks about the Cloudflare tunnel.
6. The username and password (and the tunnel URL, if you started one) are in the box it prints, and already on your clipboard.
7. Open the address copyparty prints (or the tunnel URL) and log in with them.

## Linux and macOS

1. Make a folder for the transfer: `mkdir ~/transfer` (or wherever you like, just not your home folder itself).
2. Put `partydrop.sh` in it.
3. `cd ~/transfer`
4. Run `sh partydrop.sh`. No `chmod +x` needed when you call it through `sh`.
5. Answer `y` or `n` when it asks about the Cloudflare tunnel.
6. The username and password (and the tunnel URL, if you started one) are in the box it prints, and already on your clipboard.
7. Open the address copyparty prints (or the tunnel URL) and log in with them.

The first run takes a minute: it downloads copyparty, sets up a Python environment in `pdd/venv`, and installs Pillow and mutagen into it for thumbnails and media tags. Later runs start in a couple of seconds.

## Flags

Both launchers take the same options. Linux and macOS use short flags, Windows uses full names:

```sh
sh partydrop.sh -t -p 8080
```

```powershell
powershell -ExecutionPolicy Bypass -File .\partydrop.ps1 -Tunnel -Port 8080
```

| Linux and macOS (`partydrop.sh`) | Windows (`partydrop.ps1`) | What it does |
| --- | --- | --- |
| `-t` | `-Tunnel` | Start the tunnel without asking |
| `-T` | `-NoTunnel` | Skip the tunnel without asking |
| `-l` | `-LocalOnly` | Listen on `127.0.0.1` (and `::1`) only. Nothing on the LAN can connect. |
| `-p PORT` | `-Port PORT` | Listen port, default 3923 |
| `-d DIR` | `-Path DIR` | Share `DIR` instead of the script's folder (see [Sharing a folder somewhere else](#sharing-a-folder-somewhere-else)) |
| `-o` | `-Offline` | Skip the update checks and use what's already in `pdd/` |
| `-u` | `-Update` | Update partydrop without asking when a new version is out (see [Updating partydrop](#updating-partydrop)) |
| `-n` | `-NoClipboard` | Don't copy the login to the clipboard |
| `-r` | `-ReuseLogin` | Reuse the username and password from the last run instead of making new ones |
| `-h` | `-Help` | Show usage |

`-l` and `-t` work together: the tunnel still reaches copyparty through localhost, but your LAN can't.

`-r` is for when the same people will be back, so you don't have to send them a new login every time. Only the login carries over: the tunnel URL is still new every launch, and so is everything else in the config. If there's no login from a previous run to reuse, partydrop says so and makes a new one. A login you reuse stays good for as long as you keep reusing it, so drop `-r` once the people who had it no longer need it.

On Windows, stick to the full names. PowerShell accepts any unambiguous start of a name and ignores case, so `-T` there means `-Tunnel`, the opposite of `-T` on Linux and macOS. And `-P` is an error there, since it could be `-Port` or `-Path`.

If there's no terminal to ask on (cron, a pipe, a scheduled task) and you didn't pass a tunnel flag, partydrop skips the tunnel.

## Sharing a folder somewhere else

By default partydrop shares the folder the script sits in. `-d DIR` / `-Path DIR` shares `DIR` instead:

```sh
sh partydrop.sh -d ~/transfer
```

```powershell
powershell -ExecutionPolicy Bypass -File .\partydrop.ps1 -Path D:\Transfer
```

The script and `pdd/` stay where they are. Only the shared folder changes, so one copy of partydrop can serve a different folder each time.

Why bother? Because `pdd/` holds the config with the login in it. When `pdd/` sits inside the shared folder, partydrop hides it, and that's fine for the partydrop login. But it's still nested in the share, which is what copyparty warns about on Windows and macOS (more on that under [Your own copyparty settings](#your-own-copyparty-settings)). Share a folder outside the script's folder and `pdd/` isn't in the share at all.

- `DIR` can be relative; partydrop turns it into a full path and shows it in the box as "Sharing:".
- copyparty writes nothing into `DIR` itself except what people upload. Its databases, thumbnails and state stay in `pdd/` as always.
- If `DIR` contains the script's folder (its parent, say), `pdd/` and the scripts are inside the share again, and partydrop hides them at their place in it, the same as by default. That also works when `DIR` is another name for the same folder, like different letter case on macOS, or a junction or a network path on Windows.
- partydrop refuses `pdd/` itself and anything inside it, anything that isn't a folder, and paths copyparty can't read back from its config: two spaces followed by `#` (copyparty reads that as a comment), `${` (a placeholder to copyparty), or a space at the very end.
- It isn't remembered. Pass it every time, or the next launch shares the script's folder again.

## Connecting

On the LAN, copyparty prints every address it's listening on when it starts, something like `http://192.168.1.50:3923/`. Yours depends on your network, so use whichever line says "external" or matches your subnet.

With the tunnel, use the `https://...trycloudflare.com` URL from the box. It's different every launch.

Either way, log in with the username and password from the box.

## The clipboard

As soon as it starts, partydrop puts the login on your clipboard as `URL:` (with the tunnel), `User:` and `Pass:` lines, ready to paste into a message to whoever needs it. The box says so when it worked.

That beats selecting it in the console. In the classic Windows console window, selecting text pauses everything writing to it, so copyparty stalls until you press Enter or right-click. And double-clicking a tunnel URL only grabs the piece between two dashes.

If you've turned on Windows clipboard history (Win+V), or run a clipboard manager on Linux, the password sticks around there after the session ends. Pass `-NoClipboard` or `-n` if that bothers you.

## Security advisories

partydrop turns on copyparty's version checker. Every 3 hours, copyparty checks [its advisory feed](https://github.com/9001/copyparty/security/advisories) (`https://api.copyparty.eu/advisories`, the "upgrade when you can" level). If the running version has a known vulnerability, copyparty stops on the spot rather than keep serving.

When that happens, partydrop asks whether to download the latest copyparty and restart it. Say yes, and it updates and restarts copyparty with the same login, tunnel and URL, so whoever is connected can just reload. That works even if you started with `-o` / `-Offline`, since saying yes is your go-ahead to go online. If no fixed version is out yet, partydrop says so and stops.

Say no and partydrop stops. If you started it with `-o` / `-Offline`, it reminds you that the update checks are off, so start it again without that flag to get the fix.

On Windows, if copyparty prints `*** hit enter to exit ***` when it stops, press Enter and partydrop's question comes right after. Current copyparty versions don't, because of a copyparty bug that loses the exit code on Windows; partydrop works around that by reading the advisory copyparty saved in `pdd/state/copyparty/`.

To see it happen, add this to `pdd/custom.conf`, which points copyparty at a test feed that flags every version:

```
[global]
  vc-url: https://api.copyparty.eu/advisories-test
```

Take it back out when you're done, or every launch will stop right away.

If copyparty can't reach the feed, it logs that and keeps running.

## Updating partydrop

Every launch, partydrop checks GitHub for a newer release of itself, along with copyparty and cloudflared. When there is one, it prints the new version with a link to what changed, and asks:

```
Update partydrop.sh now? [Y/n]
```

Enter or `y` updates it, and `n` carries on with the version you have. On a yes, partydrop:

1. Downloads the new script from the release and checks it against the SHA256 GitHub publishes, the same as copyparty and cloudflared. It also checks the version inside the file matches the release.
2. Keeps a copy of the script you ran in `pdd/`, as `partydrop.sh.old` or `partydrop.ps1.old`.
3. Puts the new script in place of the old one, under the same name.
4. Starts the new one right away with the same flags, so you end up where you were going, just on the new version.

If anything goes wrong along the way (a failed download, a checksum mismatch, a read-only folder), it says what and carries on with the version you have, unchanged.

- `-u` / `-Update` updates without asking. That's the one to use from a script or a scheduled task.
- With no terminal to ask on and no `-u` / `-Update`, partydrop prints that an update is out and carries on.
- `-o` / `-Offline` skips the check, like the others. It can't be combined with `-u` / `-Update`.
- Only the script you ran updates. If you keep both scripts together, the other one offers its own update the next time you run it. The README and changelog from the zip aren't updated.
- Pre-releases are never offered. If you're testing a release candidate, you're offered the final release once it's out.
- To go back, copy the `.old` file from `pdd/` over the script and run it with `-o` / `-Offline`, or it offers the update again.

ANY CHANGES YOU MADE TO THE SCRIPT ITSELF ARE REPLACED BY AN UPDATE. They're still in the `.old` copy, but only until the next update overwrites that. Put your copyparty settings in `pdd/custom.conf`, which updates never touch.

## Cloudflare Tunnel

The tunnel is one of Cloudflare's free quick tunnels, run by Cloudflare's own `cloudflared`, which partydrop downloads from [Cloudflare's releases](https://github.com/cloudflare/cloudflared/releases) and runs as it is. No Cloudflare account is involved.

Starting a tunnel means agreeing to Cloudflare's [Website and Online Services Terms of Use](https://www.cloudflare.com/website-terms/), which cover services like quick tunnels that you use without an account. Read them before you pass `-t` / `-Tunnel` or answer yes to the tunnel question. partydrop shows the same notice, with the link, every time it's about to start a tunnel, and in `-h` / `-Help`.

Quick tunnels come with no uptime guarantee, Cloudflare can rate-limit them (the "429" message in [Troubleshooting](#troubleshooting)), and its startup message says it may investigate how they're used. That's fine for a quick transfer, and one more reason partydrop isn't for permanent setups. For a tunnel that has to stay up, use a named tunnel on your own Cloudflare account; partydrop doesn't set those up.

With the tunnel on, partydrop has copyparty upload in 1 MiB requests (`u2sz: 1`). Cloudflare holds each upload request before passing it down the tunnel, and copyparty's uploader gives up on a request 9 seconds after it has sent it. With several uploads sharing the tunnel, bigger requests don't reach your machine in time, and they get dropped and retried over and over. Small requests always make it. Uploads on your LAN are a little slower while the tunnel is on; with it off, copyparty uses its usual request size. A `u2sz` line in `pdd/custom.conf` overrides it.

## Your own copyparty settings

copyparty can do a lot more than partydrop turns on: search, more accounts, extra folders shared from elsewhere, and so on. Those go in `pdd/custom.conf`.

partydrop rewrites `pdd/copyparty.conf` every launch, so don't edit that one; your changes would be gone next time. `custom.conf` is yours. partydrop creates it on the first launch, with a header explaining how it works and a few commented-out examples, and never touches it again. `copyparty.conf` includes it at the very end.

1. Open `pdd/custom.conf` in Notepad, nano, or whichever editor you like.
2. Add your settings below the header, each block under a section header like `[global]`, `[accounts]` or `[/music]`.
3. Stop partydrop and start it again, since copyparty only reads its config at startup.

Every option is in copyparty's [example config](https://github.com/9001/copyparty/blob/hovudstraum/docs/example.conf).

You can add global options, accounts and volumes, and a global option partydrop already sets, like `name`, takes your value instead. You can't take away what partydrop sets up: the shared folder at `/` and the hidden `pdd/` folder stay. Relative paths start from `pdd/`.

Deleting `custom.conf` gets you a fresh one with the header on the next launch.

If you add accounts, give them their own volumes rather than access to `/`. On Windows and macOS, copyparty warns at startup about "nested volumes on a casefolding filesystem": with case-insensitive file names, it can't fully guarantee that someone with access to `/` can't reach a hidden subfolder by changing letter case. partydrop does what it can about that. On Windows it has copyparty go by where a file really is (`xvol`), and on both it keeps the scripts and `pdd/` hidden from everyone, the partydrop login included. But copyparty itself calls the setup less than bulletproof, and `pdd/copyparty.conf` holds the partydrop login. Sharing a folder outside the script's folder with `-d` / `-Path` takes `pdd/` out of the share, and the warning with it.

## What's in pdd/

| Path | What it is |
| --- | --- |
| `copyparty.exe` / `copyparty-sfx.py` | copyparty |
| `cloudflared.exe` / `cloudflared` | cloudflared, only if you used the tunnel |
| `cloudflared.tgz` | cloudflared as downloaded, kept so it can be checked on every start (macOS) |
| `versions.txt` | Release tags of what's downloaded, so unchanged ones aren't downloaded again |
| `copyparty.conf` | The config, rewritten every launch with the new login |
| `custom.conf` | Your own copyparty settings, created once and never touched again |
| `state/` | copyparty's own state: salts, certificate, and the like |
| `tmp/` | Temp files, including copyparty's unpacked runtime |
| `python/` | Standalone Python, only if your system didn't have a usable one |
| `venv/` | Python environment with Pillow and mutagen (Linux and macOS) |
| `pip-cache/` | pip's download cache |
| `cf.log` | cloudflared output from the last tunnel attempt |
| `partydrop.sh.old` / `partydrop.ps1.old` | The script as it was before the last update, only after an update |
| `crt/`, `db/`, `hist/`, `ses.db`, `shares.db` | copyparty databases, thumbnails and sessions |

Deleting `pdd/` resets everything. The next launch downloads it all again.

On Linux and macOS, only your own account can open `pdd/`, since the login is in there. That doesn't work on a USB stick formatted as FAT or exFAT, since those have no permissions.

On Windows, when the script sits inside the shared folder:

- partydrop keeps `partydrop.ps1` open while it runs, so nobody can replace it. You can't save changes to it until you stop partydrop either.
- Links and junctions in the shared folder only work if they lead somewhere else inside it.

The username and password stay in `pdd/copyparty.conf` after you stop partydrop. They're replaced on the next launch, unless you pass `-r` / `-ReuseLogin` to keep them.

## Upgrading

### From partydrop 1.x

partydrop 2.0 keeps its files in `pdd/` instead of `cpp/`. It doesn't move or hide the old folder for you, so before the first launch of 2.0, do one of these:

- Rename `cpp` to `pdd`. That keeps your `custom.conf` and saves downloading everything again. On Linux and macOS, the Python environment usually keeps working after the move; if it doesn't, partydrop notices and rebuilds it.
- Or delete `cpp`. partydrop starts fresh in `pdd/`.

IF YOU LEAVE `cpp/` WHERE IT IS, IT'S SHARED LIKE ANY OTHER FOLDER, old config and all.

1.x has no self-update, so get 2.0 the same way you got 1.x (see [Getting it](#getting-it)). From 2.0 on, partydrop offers its own updates.

### From Launch-Cpp.ps1

1. Delete `Launch-Cpp.ps1`, since partydrop doesn't hide it from the web UI.
2. Delete the old `cpp` folder. partydrop keeps everything in `pdd` and downloads it fresh.
3. Put `partydrop.ps1` where the old script was and run it.

## Environment variables

| Variable | What it does |
| --- | --- |
| `PARTYDROP_GITHUB_TOKEN` | A GitHub token for the release checks. Unauthenticated API calls are limited to 60 an hour per IP, which shared IPs and CI runners can hit. Only ever sent to `api.github.com`. |
| `PARTYDROP_API_BASE` | Points the release checks, partydrop's own included, somewhere other than `https://api.github.com`. Only useful for testing; see `maintenance.md`. |
| `PARTYDROP_JUST_UPDATED` | Set by partydrop itself for the new copy it starts after an update, so that copy doesn't check again. Don't set it yourself, or that launch skips its update check. |

## Troubleshooting

"Could not check ... for updates (offline or rate-limited)" or "Could not check for a newer partydrop": partydrop keeps going with what it already has. If you hit the GitHub rate limit, wait an hour or set `PARTYDROP_GITHUB_TOKEN`.

"cannot create a venv (Debian and Ubuntu need python3-venv for that)": partydrop downloads a standalone Python and carries on. If you'd rather use the system one, install `python3-venv` (or whichever package your distro uses), delete `pdd/venv` and `pdd/python`, and run it again.

The tunnel fails twice: the last lines of `pdd/cf.log` are printed. Quick tunnels are a free Cloudflare service and sometimes just say no; wait a minute and try again, or answer `y` to run without the tunnel.

"curl failed (could not write the download into .../pdd/tmp ...)": curl couldn't save files inside partydrop's folder. Check free space and permissions first. If both look fine, a security policy is the likely cause: some AppArmor and SELinux setups stop programs like curl from writing into folders such as `~/bin`. Moving partydrop into an ordinary folder is the easy fix. partydrop tries wget first anyway and only falls back to curl, so this only shows up when wget is missing or failed too.

"Port 3923 is already in use on this computer": another program has the port, often a second partydrop. Stop that one, or pick another port with `-p` / `-Port`. partydrop checks this before it starts a tunnel, since the tunnel would otherwise put that other program on the internet.

"... is not the file GitHub lists": something changed copyparty or cloudflared in `pdd/` since it was downloaded, or the file got damaged. partydrop deletes it and downloads it again. If you didn't change it yourself and it keeps happening, find out what does.

"GitHub lists no SHA256 for ...": partydrop only uses files it can check. It keeps the copy you have, or stops if there isn't one.

`-l` on a machine with IPv6 turned off: partydrop only binds `::1` when it can, so this works with `127.0.0.1` alone.

Moved the folder, or upgraded your system Python: the venv notices it's broken and rebuilds itself on the next launch.

## License, credits and trademarks

partydrop is MIT licensed. See `LICENSE`.

partydrop is an independent project. It isn't affiliated with, endorsed by or sponsored by Cloudflare, Inc. or the copyparty project.

[copyparty](https://github.com/9001/copyparty) is made by 9001 (ed) and released under the MIT license. Every file-sharing feature you get from partydrop is copyparty's work; partydrop downloads it unmodified from [copyparty's releases](https://github.com/9001/copyparty/releases) and sets it up.

`cloudflared` is Cloudflare's software, released under the Apache 2.0 license, and downloaded unmodified from [Cloudflare's releases](https://github.com/cloudflare/cloudflared/releases). Cloudflare and Cloudflare Tunnel are trademarks or registered trademarks of Cloudflare, Inc. They're used here only to say what partydrop works with.

Now partydrop is running, serving its folder on your LAN (and through the tunnel if you asked for one), with everything it touched sitting in `pdd/`. Ctrl+C when you're done.
