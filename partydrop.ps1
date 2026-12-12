#Requires -Version 5.1
<#
.SYNOPSIS
    Share this folder with copyparty, over the LAN and optionally through a
    Cloudflare quick tunnel.

.DESCRIPTION
    partydrop downloads copyparty and cloudflared into cpp\ next to this
    script, keeps them current, and keeps everything they write inside cpp\.
    Not meant for permanent deployments: start it, move files, stop it.

    https://github.com/rimoldetech/partydrop
    SPDX-License-Identifier: MIT

.PARAMETER Tunnel
    Start the Cloudflare tunnel without asking.

.PARAMETER NoTunnel
    Skip the Cloudflare tunnel without asking.

.PARAMETER LocalOnly
    Listen on 127.0.0.1 (and ::1 when available) only. No LAN access.

.PARAMETER Port
    Port to listen on. Default 3923.

.PARAMETER Offline
    Skip the update checks and use whatever is already in cpp\.

.PARAMETER NoClipboard
    Do not copy the login (and tunnel URL) to the clipboard.

.PARAMETER ReuseLogin
    Reuse the username and password from the last run instead of making new
    ones. Everything else in the config is still rewritten.

.PARAMETER Help
    Show usage and exit.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Interactive console launcher; colored console output is intended.')]
[CmdletBinding()]
param(
    [switch]$Tunnel,
    [switch]$NoTunnel,
    [switch]$LocalOnly,
    [ValidateRange(1, 65535)]
    [int]$Port = 3923,
    [switch]$Offline,
    [switch]$NoClipboard,
    [switch]$ReuseLogin,
    [switch]$Help
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
# The progress bar makes Invoke-WebRequest many times slower in 5.1.
$ProgressPreference = 'SilentlyContinue'

$PdVersion = '1.2.0'
$ApiBase = 'https://api.github.com'
if ($env:PARTYDROP_API_BASE) { $ApiBase = $env:PARTYDROP_API_BASE }

if ($Help) {
    Write-Host @"
partydrop $PdVersion

Usage: partydrop.ps1 [-Tunnel | -NoTunnel] [-LocalOnly] [-Port PORT] [-Offline] [-NoClipboard] [-ReuseLogin] [-Help]

Shares the folder this script sits in with copyparty, over the LAN and
optionally through a Cloudflare quick tunnel.

  -Tunnel      start the tunnel without asking
  -NoTunnel    skip the tunnel without asking
  -LocalOnly   local only: listen on 127.0.0.1 and ::1, no LAN access
  -Port PORT   port to listen on (default 3923)
  -Offline     skip update checks, use what is already in cpp\
  -NoClipboard do not copy the login to the clipboard
  -ReuseLogin  reuse the username and password from the last run
  -Help        show this help

The tunnel is a Cloudflare quick tunnel. Starting one means agreeing to
Cloudflare's terms: https://www.cloudflare.com/website-terms/
"@
    exit 0
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    Write-Host 'Error: partydrop.ps1 is for Windows. On Linux and macOS, use partydrop.sh.' -ForegroundColor Red
    exit 1
}
if (-not [Environment]::Is64BitOperatingSystem) {
    Write-Host 'Error: partydrop needs 64-bit Windows (x64, or ARM64 through emulation).' -ForegroundColor Red
    exit 1
}
if ($Tunnel -and $NoTunnel) {
    Write-Host 'Error: -Tunnel and -NoTunnel cannot be used together.' -ForegroundColor Red
    exit 1
}

# Older Windows PowerShell 5.1 installs may not offer TLS 1.2 to GitHub.
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}
catch {
    Write-Verbose "Could not enable TLS 1.2: $($_.Exception.Message)"
}

# --------------------------------------------------------------------------
# Paths
# --------------------------------------------------------------------------
$script:Root = $PSScriptRoot
if (-not $script:Root) { $script:Root = (Get-Location).Path }
$script:SelfName = 'partydrop.ps1'
if ($PSCommandPath) { $script:SelfName = Split-Path -Leaf $PSCommandPath }
$script:Cpp = Join-Path $script:Root 'cpp'
$script:StateDir = Join-Path $script:Cpp 'state'
$script:TmpDir = Join-Path $script:Cpp 'tmp'
$script:VersionFile = Join-Path $script:Cpp 'versions.txt'
$script:CpBin = Join-Path $script:Cpp 'copyparty.exe'
$script:CfBin = Join-Path $script:Cpp 'cloudflared.exe'
$script:CfLog = Join-Path $script:Cpp 'cf.log'
$script:CfOut = Join-Path $script:Cpp 'cf.out.log'
$script:CfConfig = Join-Path $script:Cpp 'cloudflared.yml'
$script:ConfFile = Join-Path $script:Cpp 'copyparty.conf'
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding $false

$script:CfProcess = $null
$script:TunnelUrl = ''
$script:AdminUser = ''
$script:AdminSecret = ''
$script:Bind = '::'
$script:ExitCode = 0
$script:PortNumber = $Port
$script:OfflineMode = $Offline.IsPresent
$script:LocalOnlyMode = $LocalOnly.IsPresent
$script:ClipboardMode = -not $NoClipboard.IsPresent
$script:ReuseMode = $ReuseLogin.IsPresent

# Every path copyparty.exe (and the PyInstaller loader inside it) would write
# to outside cpp\. Saved first and restored on exit, so the console keeps its
# own environment.
$script:EnvNames = @('XDG_CONFIG_HOME', 'APPDATA', 'TEMP', 'TMP')
$script:SavedEnv = @{}

# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------
function Write-Info([string]$Message) {
    Write-Host $Message -ForegroundColor Cyan
}

function Write-Warn([string]$Message) {
    Write-Host "Warning: $Message" -ForegroundColor Yellow
}

function Get-VersionTag([string]$Key) {
    if (-not (Test-Path -LiteralPath $script:VersionFile)) { return '' }
    foreach ($line in [IO.File]::ReadAllLines($script:VersionFile)) {
        if ($line.StartsWith("$Key=")) { return $line.Substring($Key.Length + 1) }
    }
    return ''
}

function Save-VersionTag([string]$Key, [string]$Tag) {
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $script:VersionFile) {
        foreach ($line in [IO.File]::ReadAllLines($script:VersionFile)) {
            if ($line -and -not $line.StartsWith("$Key=")) { $lines.Add($line) }
        }
    }
    $lines.Add("$Key=$Tag")
    [IO.File]::WriteAllText($script:VersionFile, (($lines -join "`n") + "`n"), $script:Utf8NoBom)
}

function Get-LatestRelease([string]$Repo, [string]$Pattern) {
    # User-Agent goes through -UserAgent: Windows PowerShell 5.1 refuses it in -Headers.
    $headers = @{}
    # PARTYDROP_GITHUB_TOKEN, when set, raises the API rate limit (CI runners
    # share IPs). It is only ever sent to api.github.com.
    if ($env:PARTYDROP_GITHUB_TOKEN -and $ApiBase -eq 'https://api.github.com') {
        $headers['Authorization'] = "Bearer $($env:PARTYDROP_GITHUB_TOKEN)"
    }
    $rel = Invoke-RestMethod -Uri "$ApiBase/repos/$Repo/releases/latest" -Headers $headers -UserAgent "partydrop/$PdVersion" -UseBasicParsing -TimeoutSec 30
    $asset = $null
    foreach ($candidate in @($rel.assets)) {
        if ($candidate.name -like $Pattern) {
            $asset = $candidate
            break
        }
    }
    $info = [pscustomobject]@{ Tag = [string]$rel.tag_name; Name = ''; Url = ''; Digest = '' }
    if ($null -ne $asset) {
        $info.Name = [string]$asset.name
        $info.Url = [string]$asset.browser_download_url
        # Older assets have no digest property at all.
        $prop = $asset.PSObject.Properties['digest']
        if ($null -ne $prop -and $prop.Value -is [string] -and $prop.Value.StartsWith('sha256:')) {
            $info.Digest = $prop.Value.Substring(7).ToLowerInvariant()
        }
    }
    return $info
}

# Returns $null when the existing file should be used as it is, otherwise the
# release to download.
function Get-UpdateInfo([string]$Key, [string]$Repo, [string]$Pattern, [string]$Dest) {
    $current = Get-VersionTag -Key $Key
    $currentText = 'the existing copy'
    if ($current) { $currentText = $current }
    $exists = Test-Path -LiteralPath $Dest
    if ($script:OfflineMode) {
        if (-not $exists) { throw "-Offline was given, but $Dest is missing. Run once without -Offline first." }
        return $null
    }
    try {
        $rel = Get-LatestRelease -Repo $Repo -Pattern $Pattern
    }
    catch {
        if ($exists) {
            Write-Warn "Could not check $Repo for updates (offline or rate-limited). Using $currentText."
            return $null
        }
        throw "Could not reach the GitHub API for $Repo, and there is no local copy to fall back on. ($($_.Exception.Message))"
    }
    if (-not $rel.Url) {
        if ($exists) {
            Write-Warn "No asset matching $Pattern in $Repo $($rel.Tag). Using $currentText."
            return $null
        }
        throw "No asset matching $Pattern in $Repo $($rel.Tag)."
    }
    if ($exists -and $current -eq $rel.Tag) { return $null }
    return $rel
}

function Invoke-VerifiedDownload([string]$Url, [string]$Digest, [string]$OutFile) {
    Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
    try {
        Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -UserAgent "partydrop/$PdVersion"
    }
    catch {
        Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        Write-Warn "Download failed: $Url ($($_.Exception.Message))"
        return $false
    }
    $leaf = $Url.Substring($Url.LastIndexOf('/') + 1)
    if (-not $Digest) {
        Write-Warn "GitHub lists no SHA256 for $leaf. Accepting it unverified."
        return $true
    }
    $got = Get-Sha256Hex -Path $OutFile
    if ($got -ne $Digest) {
        Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        Write-Warn "SHA256 mismatch for $leaf. Expected $Digest, got $got."
        return $false
    }
    return $true
}

# .NET instead of Get-FileHash: Windows PowerShell 5.1 started from a
# PowerShell 7 window inherits its module path and cannot load Get-FileHash.
function Get-Sha256Hex([string]$Path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $bytes = $sha.ComputeHash($stream)
    }
    finally {
        $stream.Dispose()
        $sha.Dispose()
    }
    return ([System.BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
}

function Install-ReleaseBinary([string]$Key, [string]$Repo, [string]$AssetName, [string]$Dest) {
    $rel = Get-UpdateInfo -Key $Key -Repo $Repo -Pattern $AssetName -Dest $Dest
    if ($null -eq $rel) { return }
    Write-Info "Downloading $Key $($rel.Tag)..."
    $part = "$Dest.part"
    if (Invoke-VerifiedDownload -Url $rel.Url -Digest $rel.Digest -OutFile $part) {
        Move-Item -LiteralPath $part -Destination $Dest -Force
        Save-VersionTag -Key $Key -Tag $rel.Tag
    }
    elseif (Test-Path -LiteralPath $Dest) {
        Write-Warn "Keeping the existing $Key."
    }
    else {
        throw "Could not download $Key."
    }
}

function Close-Tunnel {
    if ($null -ne $script:CfProcess) {
        if (-not $script:CfProcess.HasExited) {
            Stop-Process -Id $script:CfProcess.Id -Force -ErrorAction SilentlyContinue
            [void]$script:CfProcess.WaitForExit(5000)
        }
        $script:CfProcess = $null
    }
}

# The URL exists as soon as Cloudflare hands it out, but it only works once
# cloudflared has connected. Wait up to 15 seconds for that, so the link works
# when it gets handed out; carry on with a note if it takes longer.
function Wait-TunnelRegistered {
    for ($i = 0; $i -lt 15; $i++) {
        $log = ''
        if (Test-Path -LiteralPath $script:CfLog) {
            $log = [string](Get-Content -LiteralPath $script:CfLog -Raw -ErrorAction SilentlyContinue)
        }
        if ($log.Contains('Registered tunnel connection')) { return }
        if ($script:CfProcess.HasExited) { break }
        Start-Sleep -Seconds 1
    }
    Write-Warn "The tunnel URL is ready, but cloudflared hasn't connected to Cloudflare yet. The link may take a minute to start working."
}

# Returns the tunnel URL, or '' after two failed attempts.
function Open-Tunnel {
    [IO.File]::WriteAllText($script:CfConfig, "no-autoupdate: true`n", $script:Utf8NoBom)
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        Remove-Item -LiteralPath $script:CfLog, $script:CfOut -Force -ErrorAction SilentlyContinue
        Write-Info "Starting Cloudflare tunnel (attempt $attempt of 2)..."
        # Start-Process joins the list with spaces, so quote the path ourselves.
        $cfArgs = @('tunnel', '--config', "`"$($script:CfConfig)`"", '--no-autoupdate', '--url', "http://localhost:$($script:PortNumber)")
        $script:CfProcess = Start-Process -FilePath $script:CfBin -ArgumentList $cfArgs -NoNewWindow -PassThru `
            -RedirectStandardError $script:CfLog -RedirectStandardOutput $script:CfOut
        for ($waited = 0; $waited -lt 20; $waited++) {
            Start-Sleep -Seconds 1
            $log = ''
            if (Test-Path -LiteralPath $script:CfLog) {
                $log = [string](Get-Content -LiteralPath $script:CfLog -Raw -ErrorAction SilentlyContinue)
            }
            # The lookahead skips api.trycloudflare.com, which shows up in errors.
            $found = [regex]::Match($log, 'https://(?!api\.)[a-z0-9-]+\.trycloudflare\.com')
            if ($found.Success) {
                Wait-TunnelRegistered
                return $found.Value
            }
            if ($log.Contains('status 429')) {
                Write-Warn 'Cloudflare is rate-limiting quick tunnels from this address. Waiting a few minutes before trying again usually fixes it.'
                break
            }
            if ($log.Contains('failed to request quick Tunnel') -or $log.Contains('quick tunnel provisioning failed')) {
                Write-Warn 'Cloudflare refused the quick tunnel request.'
                break
            }
            if ($script:CfProcess.HasExited) {
                Write-Warn 'cloudflared exited early.'
                break
            }
        }
        Close-Tunnel
        if ($attempt -lt 2) {
            Write-Info 'Retrying in 2 seconds...'
            Start-Sleep -Seconds 2
        }
    }
    Write-Warn 'Could not start the Cloudflare tunnel. Last lines of cpp\cf.log:'
    if (Test-Path -LiteralPath $script:CfLog) {
        Get-Content -LiteralPath $script:CfLog -Tail 5 | ForEach-Object { Write-Host "  $_" }
    }
    return ''
}

# Puts the login on the clipboard, so nobody has to select text in a console
# that copyparty keeps writing to. Returns $false when there is no clipboard
# to use (a service, CI, some remote sessions).
function Copy-LoginToClipboard([string]$Text) {
    try {
        Set-Clipboard -Value $Text
        return $true
    }
    catch {
        Write-Verbose "Set-Clipboard failed: $($_.Exception.Message)"
    }
    try {
        $clip = Join-Path $env:SystemRoot 'System32\clip.exe'
        if (Test-Path -LiteralPath $clip) {
            $Text | & $clip
            return ($LASTEXITCODE -eq 0)
        }
    }
    catch {
        Write-Verbose "clip.exe failed: $($_.Exception.Message)"
    }
    return $false
}

# Reads the login from the [accounts] section of the last run's config, in the
# form partydrop writes it. Returns $false when there is none to reuse.
function Read-SavedLogin {
    if (-not (Test-Path -LiteralPath $script:ConfFile)) { return $false }
    $inAccounts = $false
    foreach ($line in [IO.File]::ReadAllLines($script:ConfFile)) {
        if ($line.StartsWith('[')) {
            $inAccounts = ($line.Trim() -eq '[accounts]')
            continue
        }
        if ($inAccounts -and $line -match '^\s+([A-Za-z0-9_]+):\s*([A-Za-z0-9]+)\s*$') {
            $script:AdminUser = $Matches[1]
            $script:AdminSecret = $Matches[2]
            return $true
        }
    }
    return $false
}

function Write-TunnelTerm {
    Write-Info "The tunnel is a Cloudflare quick tunnel. Starting one means agreeing to Cloudflare's terms: https://www.cloudflare.com/website-terms/"
}

function Read-YesNo([string]$Prompt, [bool]$DefaultYes = $false) {
    $answer = Read-Host -Prompt $Prompt
    if ([string]::IsNullOrWhiteSpace($answer)) { return $DefaultYes }
    return ($answer.Trim() -match '^(y|yes)$')
}

# On Windows, copyparty loses vc-exit's exit code 112: its shutdown runs on a
# separate signal thread there, and sys.exit on that thread only ends the
# thread, so the process exits 0. So when copyparty stops by itself, check the
# advisory feed it cached, the same way copyparty does: any open advisory for
# copyparty whose patched version is newer than the one running.
function Test-AdvisoryHit {
    $cache = Join-Path $script:StateDir 'copyparty\vuln_advisory.json'
    if (-not (Test-Path -LiteralPath $cache)) { return $false }
    try {
        $current = [version]((Get-VersionTag -Key 'copyparty').TrimStart('v'))
        $text = [IO.File]::ReadAllText($cache)
        # First line is the feed URL, the rest is the feed itself.
        $parsed = ConvertFrom-Json -InputObject $text.Substring($text.IndexOf("`n") + 1)
    }
    catch {
        Write-Verbose "Could not read the advisory cache: $($_.Exception.Message)"
        return $false
    }
    foreach ($adv in $parsed) {
        try {
            $state = $adv.PSObject.Properties['state']
            if ($null -ne $state -and $state.Value -eq 'closed') { continue }
            foreach ($vuln in $adv.vulnerabilities) {
                if ([string]$vuln.package.name -ne 'copyparty') { continue }
                $patched = [version](([string]$vuln.patched_versions).Trim().Trim('.', 'v'))
                if ($current -lt $patched) { return $true }
            }
        }
        catch {
            Write-Verbose "Skipping an advisory that could not be read: $($_.Exception.Message)"
        }
    }
    return $false
}

# copyparty exited 112: its version checker found a security advisory for this
# version (vc-url and vc-exit in the config). Offers to update and returns
# $true when there is a newer copyparty to restart with.
function Invoke-AdvisoryUpdate {
    $old = Get-VersionTag -Key 'copyparty'
    $oldText = 'this version'
    if ($old) { $oldText = $old }
    Write-Host ''
    Write-Warn "copyparty stopped itself: $oldText has a known security advisory (details in copyparty's output above, and at https://github.com/9001/copyparty/security/advisories)."
    if (-not (Test-InteractiveInput)) {
        Write-Warn 'No console to ask on. Update copyparty by starting partydrop again without -Offline.'
        return $false
    }
    if (Read-YesNo -Prompt 'Download the latest copyparty and restart it? [Y/n]' -DefaultYes $true) {
        # Saying yes is permission to go online, even with -Offline.
        $wasOffline = $script:OfflineMode
        $script:OfflineMode = $false
        try {
            Install-ReleaseBinary -Key 'copyparty' -Repo '9001/copyparty' -AssetName 'copyparty.exe' -Dest $script:CpBin
        }
        catch {
            Write-Warn "Update failed: $($_.Exception.Message)"
        }
        finally {
            $script:OfflineMode = $wasOffline
        }
        $new = Get-VersionTag -Key 'copyparty'
        if (-not $new -or $new -eq $old) {
            Write-Warn "No newer copyparty than $oldText could be downloaded. The fix may not be released yet; check the advisory and try again later."
            return $false
        }
        Write-Info "Updated copyparty $old to $new. Restarting it with the same login and tunnel..."
        return $true
    }
    if ($script:OfflineMode) {
        Write-Warn 'You started partydrop with -Offline, which skips update checks. Start it again without -Offline to get the fixed copyparty.'
    }
    else {
        Write-Info 'Start partydrop again later. It checks for a newer copyparty on every launch.'
    }
    return $false
}

function Test-InteractiveInput {
    try { return (-not [Console]::IsInputRedirected) }
    catch { return $true }
}

# copyparty exits if one of its addresses fails to bind, and ::1 fails when
# IPv6 is turned off. So only add it when it can be bound.
function Test-Ipv6Loopback {
    try {
        $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::IPv6Loopback, 0)
        $listener.Start()
        $listener.Stop()
        return $true
    }
    catch {
        return $false
    }
}

function Get-RandomString([int]$Length, [string]$Chars) {
    # Bytes at or above the last whole multiple of the set size are thrown
    # away, so every character is equally likely.
    $limit = 256 - (256 % $Chars.Length)
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $buf = New-Object byte[] 1
    $sb = New-Object System.Text.StringBuilder
    try {
        while ($sb.Length -lt $Length) {
            $rng.GetBytes($buf)
            if ($buf[0] -lt $limit) { [void]$sb.Append($Chars[$buf[0] % $Chars.Length]) }
        }
    }
    finally {
        $rng.Dispose()
    }
    return $sb.ToString()
}

# The block between the markers must match copyparty.conf.in byte for byte.
# tools/check-template.sh enforces that.
# >>> copyparty.conf.in
$script:ConfTemplate = @'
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
  ..
  accs:
    A: @USERNAME@

[/cpp]
  .

@MASK_LINES@
% custom.conf
'@
# <<< copyparty.conf.in

# Written once to cpp\custom.conf when it does not exist, then left alone.
# Must match custom.conf.in; tools/check-template.sh enforces that too.
# >>> custom.conf.in
$script:CustomTemplate = @'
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
# partydrop sets up (the shared folder at /, the hidden cpp folder). A global
# option partydrop already sets, such as name, takes the value from here,
# since this file comes later.
#
# Relative paths start from the cpp folder. Every option is listed in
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
'@
# <<< custom.conf.in

function Write-CopypartyConfig {
    $customFile = Join-Path $script:Cpp 'custom.conf'
    if (-not (Test-Path -LiteralPath $customFile)) {
        $customText = ($script:CustomTemplate -replace "`r`n", "`n") + "`n"
        [IO.File]::WriteAllText($customFile, $customText, $script:Utf8NoBom)
    }

    $siteLine = '# no tunnel'
    if ($script:TunnelUrl) { $siteLine = "site: $($script:TunnelUrl)/" }

    # One masking volume per launcher next to this script. A volume pointing
    # at a file that does not exist would make copyparty create a folder.
    $masks = New-Object System.Text.StringBuilder
    $seen = @{}
    foreach ($name in @($script:SelfName, 'partydrop.sh', 'partydrop.ps1')) {
        if ($seen.ContainsKey($name)) { continue }
        $seen[$name] = $true
        if (Test-Path -LiteralPath (Join-Path $script:Root $name) -PathType Leaf) {
            [void]$masks.Append("[/$name]`n  ../$name`n`n")
        }
    }

    $text = ($script:ConfTemplate -replace "`r`n", "`n")
    $text = $text.Replace('@PORT@', [string]$script:PortNumber)
    $text = $text.Replace('@BIND@', $script:Bind)
    $text = $text.Replace('@USERNAME@', $script:AdminUser)
    $text = $text.Replace('@PASSWORD@', $script:AdminSecret)
    $text = $text.Replace('@SITE_LINE@', $siteLine)
    $text = $text.Replace('@MASK_LINES@', $masks.ToString())
    if (-not $text.EndsWith("`n")) { $text += "`n" }
    # Out-File -Encoding utf8 in 5.1 would put a BOM in front of [global].
    [IO.File]::WriteAllText($script:ConfFile, $text, $script:Utf8NoBom)
}

function Invoke-Main {
    foreach ($dir in @($script:Cpp, $script:StateDir, $script:TmpDir)) {
        if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Force -Path $dir) }
    }

    foreach ($name in $script:EnvNames) {
        $script:SavedEnv[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }
    [Environment]::SetEnvironmentVariable('XDG_CONFIG_HOME', $script:StateDir, 'Process')
    [Environment]::SetEnvironmentVariable('APPDATA', $script:StateDir, 'Process')
    [Environment]::SetEnvironmentVariable('TEMP', $script:TmpDir, 'Process')
    [Environment]::SetEnvironmentVariable('TMP', $script:TmpDir, 'Process')

    Install-ReleaseBinary -Key 'copyparty' -Repo '9001/copyparty' -AssetName 'copyparty.exe' -Dest $script:CpBin

    $useTunnel = $Tunnel.IsPresent
    if (-not $Tunnel -and -not $NoTunnel) {
        if (Test-InteractiveInput) {
            Write-TunnelTerm
            $useTunnel = Read-YesNo -Prompt 'Launch Cloudflare Tunnel? [y/N]'
        }
        else {
            Write-Info 'No console to ask on, so no tunnel. Use -Tunnel to start one.'
        }
    }

    if ($useTunnel) {
        # Asked about it above already, unless -Tunnel skipped the question.
        if ($Tunnel) { Write-TunnelTerm }
        Install-ReleaseBinary -Key 'cloudflared' -Repo 'cloudflare/cloudflared' -AssetName 'cloudflared-windows-amd64.exe' -Dest $script:CfBin
        $script:TunnelUrl = Open-Tunnel
        if (-not $script:TunnelUrl) {
            if (-not ((Test-InteractiveInput) -and (Read-YesNo -Prompt 'Tunnel failed. Run without it? [y/N]'))) {
                throw 'Tunnel failed, stopping.'
            }
        }
    }

    $reused = $false
    if ($script:ReuseMode) {
        $reused = Read-SavedLogin
        if (-not $reused) { Write-Warn 'No saved login in cpp\copyparty.conf to reuse, so making a new one.' }
    }
    if (-not $reused) {
        # A random username as well as a random password, so a login attempt
        # has to guess both.
        $script:AdminUser = 'admin_' + (Get-RandomString -Length 6 -Chars 'abcdefghijklmnopqrstuvwxyz0123456789')
        $script:AdminSecret = Get-RandomString -Length 20 -Chars 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'
    }
    if ($script:LocalOnlyMode) {
        $script:Bind = '127.0.0.1'
        if (Test-Ipv6Loopback) { $script:Bind = '127.0.0.1,::1' }
    }
    Write-CopypartyConfig

    $copied = $false
    if ($script:ClipboardMode) {
        $login = New-Object System.Collections.Generic.List[string]
        if ($script:TunnelUrl) { $login.Add("URL:  $($script:TunnelUrl)") }
        $login.Add("User: $($script:AdminUser)")
        $login.Add("Pass: $($script:AdminSecret)")
        $copied = Copy-LoginToClipboard -Text ($login -join "`r`n")
    }

    Write-Host ''
    Write-Host '==================================================' -ForegroundColor Yellow
    if ($reused) {
        Write-Host "  partydrop $PdVersion (login reused from the last run)" -ForegroundColor Yellow
    }
    else {
        Write-Host "  partydrop $PdVersion (session only)" -ForegroundColor Yellow
    }
    Write-Host "  Sharing: $($script:Root)" -ForegroundColor Yellow
    Write-Host "  User:    $($script:AdminUser)" -ForegroundColor Green
    Write-Host "  Pass:    $($script:AdminSecret)" -ForegroundColor Green
    if ($script:TunnelUrl) {
        Write-Host "  URL:     $($script:TunnelUrl)" -ForegroundColor Cyan
    }
    if ($script:LocalOnlyMode) {
        Write-Host "  Local only: http://localhost:$($script:PortNumber)" -ForegroundColor Yellow
    }
    if ($copied) {
        Write-Host '  Login copied to the clipboard, ready to paste.' -ForegroundColor Cyan
    }
    elseif ($script:ClipboardMode) {
        Write-Host '  No clipboard available here; copy the login from above.' -ForegroundColor Yellow
    }
    Write-Host '==================================================' -ForegroundColor Yellow
    Write-Host ''

    Push-Location -LiteralPath $script:Cpp
    try {
        while ($true) {
            & $script:CpBin -c $script:ConfFile
            $script:ExitCode = $LASTEXITCODE
            # Getting here means copyparty stopped by itself: Ctrl+C stops this
            # script too. 112 is vc-exit (a security advisory covers this
            # version); on Windows it arrives as 0, so check the cache as well.
            $advisory = ($script:ExitCode -eq 112) -or (($script:ExitCode -eq 0) -and (Test-AdvisoryHit))
            if (-not $advisory) { break }
            $script:ExitCode = 112
            if (-not (Invoke-AdvisoryUpdate)) { break }
        }
    }
    finally {
        Pop-Location
    }
}

try {
    Invoke-Main
}
catch {
    Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Red
    $script:ExitCode = 1
}
finally {
    if ($null -ne $script:CfProcess) {
        Write-Host 'Stopping tunnel...' -ForegroundColor Gray
        Close-Tunnel
    }
    foreach ($name in $script:SavedEnv.Keys) {
        [Environment]::SetEnvironmentVariable($name, $script:SavedEnv[$name], 'Process')
    }
}
exit $script:ExitCode
