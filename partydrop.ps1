#Requires -Version 5.1
<#
.SYNOPSIS
    Share this folder with copyparty, over the LAN and optionally through a
    Cloudflare quick tunnel.

.DESCRIPTION
    partydrop downloads copyparty and cloudflared into pdd\ next to this
    script, keeps them current, and keeps everything they write inside pdd\.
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

.PARAMETER Path
    Share this folder instead of the one the script sits in.

.PARAMETER Offline
    Skip the update checks and use whatever is already in pdd\.

.PARAMETER Update
    Update partydrop itself without asking when a new version is out.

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
    [string]$Path,
    [switch]$Offline,
    [switch]$Update,
    [switch]$NoClipboard,
    [switch]$ReuseLogin,
    [switch]$Help
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
# The progress bar makes Invoke-WebRequest many times slower in 5.1.
$ProgressPreference = 'SilentlyContinue'

$PdVersion = '2.0.3'
$ApiBase = 'https://api.github.com'
if ($env:PARTYDROP_API_BASE) { $ApiBase = $env:PARTYDROP_API_BASE }

# The parameters as given, for starting the new copy after an update.
$script:LaunchParams = @{}
foreach ($key in $PSBoundParameters.Keys) { $script:LaunchParams[$key] = $PSBoundParameters[$key] }

if ($Help) {
    Write-Host @"
partydrop $PdVersion

Usage: partydrop.ps1 [-Tunnel | -NoTunnel] [-LocalOnly] [-Port PORT] [-Path DIR] [-Offline | -Update] [-NoClipboard] [-ReuseLogin] [-Help]

Shares the folder this script sits in (or DIR) with copyparty, over the LAN
and optionally through a Cloudflare quick tunnel.

  -Tunnel      start the tunnel without asking
  -NoTunnel    skip the tunnel without asking
  -LocalOnly   local only: listen on 127.0.0.1 and ::1, no LAN access
  -Port PORT   port to listen on (default 3923)
  -Path DIR    share DIR instead of the folder this script sits in
  -Offline     skip update checks, use what is already in pdd\
  -Update      update partydrop without asking when a new version is out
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
if ($Offline -and $Update) {
    Write-Host 'Error: -Offline and -Update cannot be used together.' -ForegroundColor Red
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
$script:SelfPath = $PSCommandPath
if ($PSCommandPath) { $script:SelfName = Split-Path -Leaf $PSCommandPath }
$script:SelfRepo = 'rimoldetech/partydrop'
$script:Pdd = Join-Path $script:Root 'pdd'
$script:StateDir = Join-Path $script:Pdd 'state'
$script:TmpDir = Join-Path $script:Pdd 'tmp'
$script:VersionFile = Join-Path $script:Pdd 'versions.txt'
$script:CpBin = Join-Path $script:Pdd 'copyparty.exe'
$script:CfBin = Join-Path $script:Pdd 'cloudflared.exe'
$script:CfLog = Join-Path $script:Pdd 'cf.log'
$script:CfOut = Join-Path $script:Pdd 'cf.out.log'
$script:CfConfig = Join-Path $script:Pdd 'cloudflared.yml'
$script:ConfFile = Join-Path $script:Pdd 'copyparty.conf'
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
$script:UpdateMode = $Update.IsPresent
$script:ShareGiven = $PSBoundParameters.ContainsKey('Path')
$script:ShareArg = $Path
# Set by Resolve-ShareFolder.
$script:Share = $script:Root
$script:ShareIsRoot = $true
$script:MaskOn = $true
$script:MaskPrefix = ''
# The launchers, held open while copyparty runs. See Lock-Launcher.
$script:HeldFiles = New-Object System.Collections.Generic.List[IDisposable]

# Every path copyparty.exe (and the PyInstaller loader inside it) would write
# to outside pdd\. Saved first and restored on exit, so the console keeps its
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

# One line of cloudflared's log, with its ERR level in red and WRN in yellow
# so the reason a tunnel failed stands out. Same colours as partydrop for
# Android.
function Write-CfLine([string]$Line) {
    if ($Line -match '^(\S+ )(ERR|WRN)( .*)?$') {
        $colour = if ($Matches[2] -eq 'ERR') { 'Red' } else { 'Yellow' }
        Write-Host "  $($Matches[1])" -NoNewline
        Write-Host $Matches[2] -ForegroundColor $colour -NoNewline
        Write-Host "$($Matches[3])"
    } else {
        Write-Host "  $Line"
    }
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
    if ($exists -and $current -eq $rel.Tag) {
        # Checked on every start, not only after downloading: this file gets
        # run, and something may have changed it since.
        if (-not $rel.Digest -or (Get-Sha256Hex -Path $Dest) -eq $rel.Digest) { return $null }
        Write-Warn "$Dest is not the file GitHub lists for $Key $($rel.Tag). Deleting it and downloading it again."
        # Gone before the download, so a failed one can't fall back on it.
        Remove-Item -LiteralPath $Dest -Force
    }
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
        Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        Write-Warn "GitHub lists no SHA256 for $leaf, so there is nothing to check it against. Not using it."
        return $false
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

# Stops when something already listens on the port. Otherwise the tunnel would
# put that program on the internet: until copyparty gives up on the port, or
# for as long as partydrop runs when the two only overlap on IPv4 or IPv6.
function Assert-PortFree {
    $listeners = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    foreach ($endpoint in $listeners) {
        if ($endpoint.Port -eq $script:PortNumber) {
            throw "Port $($script:PortNumber) is already in use on this computer, maybe by another partydrop. Stop that program, or pick another port with -Port."
        }
    }
}

# Returns the tunnel URL, or '' after two failed attempts.
function Open-Tunnel {
    [IO.File]::WriteAllText($script:CfConfig, "no-autoupdate: true`n", $script:Utf8NoBom)
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        Remove-Item -LiteralPath $script:CfLog, $script:CfOut -Force -ErrorAction SilentlyContinue
        Write-Info "Starting Cloudflare tunnel (attempt $attempt of 2)..."
        # Start-Process joins the list with spaces, so quote the path ourselves.
        $cfArgs = @('tunnel', '--config', "`"$($script:CfConfig)`"", '--no-autoupdate', '--url', "http://127.0.0.1:$($script:PortNumber)")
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
    Write-Warn 'Could not start the Cloudflare tunnel. Last lines of pdd\cf.log:'
    if (Test-Path -LiteralPath $script:CfLog) {
        Get-Content -LiteralPath $script:CfLog -Tail 5 | ForEach-Object { Write-CfLine $_ }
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

# True when copyparty can read the text back from its config as is. copyparty
# cuts a line at "  #" (a comment), strips trailing spaces, and treats ${...}
# in a volume path as a per-user placeholder.
function Test-ConfigSafe([string]$Text) {
    if ($Text.Contains('  #') -or $Text.Contains('${') -or $Text.Contains("`n") -or $Text.Contains("`r")) { return $false }
    return ($Text -eq $Text.TrimEnd())
}

# A full path without a trailing backslash, except for a drive root (C:\).
function Get-NormalPath([string]$Dir) {
    $full = [IO.Path]::GetFullPath($Dir)
    if ($full.Length -gt 3 -and $full.EndsWith('\')) { $full = $full.TrimEnd('\') }
    return $full
}

# Where a folder really is, with junctions, links and subst drives followed.
# $Dir as it came when Windows won't say.
function Get-RealPath([string]$Dir) {
    try {
        if (-not ('PartydropRealPath' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;
public static class PartydropRealPath {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetFinalPathNameByHandleW(SafeFileHandle handle, StringBuilder path, uint size, uint flags);
    public static string Get(string dir) {
        // Share everything, open an existing folder, FILE_FLAG_BACKUP_SEMANTICS.
        using (SafeFileHandle handle = CreateFileW(dir, 0, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero)) {
            if (handle.IsInvalid) return "";
            StringBuilder path = new StringBuilder(32768);
            uint length = GetFinalPathNameByHandleW(handle, path, (uint)path.Capacity, 0);
            return length == 0 || length >= path.Capacity ? "" : path.ToString();
        }
    }
}
'@
        }
        $real = [PartydropRealPath]::Get($Dir)
        if ($real.StartsWith('\\?\UNC\')) { $real = '\\' + $real.Substring(8) }
        elseif ($real.StartsWith('\\?\')) { $real = $real.Substring(4) }
        if ($real) { return (Get-NormalPath -Dir $real) }
    }
    catch {
        Write-Verbose "Could not resolve ${Dir}: $($_.Exception.Message)"
    }
    return $Dir
}

# Sets the shared folder from -Path. MaskOn is true when pdd\ is inside it, so
# pdd\ and the launchers need hiding; MaskPrefix is where they sit, relative to
# it ('' when the shared folder is the script folder).
#
# One folder can have many names (a junction, a subst drive, a network path),
# so this goes by more than the names: it puts a file with a random name in
# pdd\ and looks for it from the shared folder.
function Resolve-ShareFolder {
    if (-not $script:ShareGiven) { return }
    if (-not $script:ShareArg) { throw '-Path needs a folder.' }
    $item = Get-Item -LiteralPath $script:ShareArg -Force -ErrorAction SilentlyContinue
    if ($null -eq $item -or $item -isnot [IO.DirectoryInfo]) { throw "-Path: not a folder: $($script:ShareArg)" }
    $full = Get-NormalPath -Dir $item.FullName
    $realShare = Get-RealPath -Dir $full
    $realRoot = Get-RealPath -Dir (Get-NormalPath -Dir $script:Root)
    $script:Share = $full
    $script:ShareIsRoot = $false
    $script:MaskOn = $false
    $marker = 'tmp\pd-' + (Get-RandomString -Length 20 -Chars 'abcdefghijklmnopqrstuvwxyz0123456789')
    $markerFile = Join-Path $script:Pdd $marker
    [IO.File]::WriteAllText($markerFile, '')
    try {
        # Is the shared folder pdd\ or in it? Look from there upwards.
        $realPdd = Join-Path $realRoot 'pdd'
        for ($dir = $realShare; $dir; $dir = [IO.Path]::GetDirectoryName($dir)) {
            if ($dir -eq $realPdd -or [IO.File]::Exists((Join-Path $dir $marker))) {
                throw "-Path: cannot share pdd\ or a folder inside it, since that's where the login is kept: $full"
            }
        }
        # Is pdd\ in the shared folder? Try the script's folder, then the way
        # down to it from each folder above.
        $below = ''
        for ($dir = $realRoot; $dir; $dir = [IO.Path]::GetDirectoryName($dir)) {
            if ($dir -eq $realShare -or [IO.File]::Exists((Join-Path $full "$($below)pdd\$marker"))) {
                $script:MaskOn = $true
                $script:MaskPrefix = $below.Replace('\', '/')
                break
            }
            $below = [IO.Path]::GetFileName($dir) + '\' + $below
        }
    }
    finally {
        Remove-Item -LiteralPath $markerFile -Force -ErrorAction SilentlyContinue
    }
    if ($script:MaskOn -and -not $script:MaskPrefix) {
        # The script folder itself, whatever name it was given by.
        $script:Share = Get-NormalPath -Dir $script:Root
        $script:ShareIsRoot = $true
        return
    }
    if (-not (Test-ConfigSafe -Text $full)) {
        throw "-Path: copyparty cannot read this path from its config (it has two spaces before a #, a `${, or ends in a space): $full"
    }
    if (-not (Test-ConfigSafe -Text $script:MaskPrefix)) {
        throw "-Path: copyparty cannot read the path to the script folder from its config (it has two spaces before a #, a `${, or ends in a space): $($script:MaskPrefix)"
    }
}

# X.Y.Z or X.Y.Z-something, with or without a leading v, as three numbers and
# the pre-release label. $null for anything else.
function Split-PdVersion([string]$Text) {
    $m = [regex]::Match($Text, '^v?([0-9]+)\.([0-9]+)\.([0-9]+)(?:-(.+))?$')
    if (-not $m.Success) { return $null }
    return [pscustomobject]@{
        Parts = @([decimal]$m.Groups[1].Value, [decimal]$m.Groups[2].Value, [decimal]$m.Groups[3].Value)
        Pre   = $m.Groups[4].Value
    }
}

# True when version $Candidate is newer than $Current. A release beats its own
# pre-releases (1.3.0 is newer than 1.3.0-rc2), and rc10 comes after rc9.
function Test-NewerVersion([string]$Candidate, [string]$Current) {
    $a = Split-PdVersion -Text $Candidate
    $b = Split-PdVersion -Text $Current
    if ($null -eq $a -or $null -eq $b) { return $false }
    for ($i = 0; $i -lt 3; $i++) {
        if ($a.Parts[$i] -ne $b.Parts[$i]) { return ($a.Parts[$i] -gt $b.Parts[$i]) }
    }
    if (-not $a.Pre) { return [bool]$b.Pre }
    if (-not $b.Pre) { return $false }
    $ma = [regex]::Match($a.Pre, '^([^0-9]*)([0-9]+)$')
    $mb = [regex]::Match($b.Pre, '^([^0-9]*)([0-9]+)$')
    if ($ma.Success -and $mb.Success -and $ma.Groups[1].Value -ceq $mb.Groups[1].Value) {
        return ([decimal]$ma.Groups[2].Value -gt [decimal]$mb.Groups[2].Value)
    }
    return ([string]::CompareOrdinal($a.Pre, $b.Pre) -gt 0)
}

# Checks GitHub for a newer partydrop and, on a yes (or -Update), replaces this
# script with it. The old one goes to pdd\ as a .old copy. Returns $true when
# replaced, for Invoke-Main to start the new copy.
function Invoke-SelfUpdate {
    if ($env:PARTYDROP_JUST_UPDATED) {
        # This is the new copy, started by the old one a moment ago.
        [Environment]::SetEnvironmentVariable('PARTYDROP_JUST_UPDATED', $null, 'Process')
        return $false
    }
    if ($script:OfflineMode -or -not $script:SelfPath) { return $false }
    try {
        $rel = Get-LatestRelease -Repo $script:SelfRepo -Pattern 'partydrop.ps1'
    }
    catch {
        Write-Warn "Could not check for a newer partydrop: $($_.Exception.Message)"
        return $false
    }
    $newVersion = $rel.Tag
    if ($newVersion.StartsWith('v')) { $newVersion = $newVersion.Substring(1) }
    if (-not (Test-NewerVersion -Candidate $newVersion -Current $PdVersion)) { return $false }
    Write-Info "partydrop $newVersion is out (this is $PdVersion). What's new: https://github.com/$($script:SelfRepo)/releases/tag/$($rel.Tag)"
    if (-not $rel.Url) {
        Write-Warn "That release has no partydrop.ps1 attached. Carrying on with $PdVersion."
        return $false
    }
    if (-not $script:UpdateMode) {
        if (-not (Test-InteractiveInput)) {
            Write-Info 'No console to ask on, so not updating. Use -Update to update without asking.'
            return $false
        }
        if (-not (Read-YesNo -Prompt "Update $($script:SelfName) now? [Y/n]" -DefaultYes $true)) { return $false }
    }
    $download = Join-Path $script:TmpDir 'pd-self.ps1'
    if (-not (Invoke-VerifiedDownload -Url $rel.Url -Digest $rel.Digest -OutFile $download)) {
        Write-Warn "Could not download partydrop $newVersion. Carrying on with $PdVersion."
        return $false
    }
    $backup = Join-Path $script:Pdd "$($script:SelfName).old"
    try {
        $gotVersion = ''
        $pattern = '^\$PdVersion = ' + "'([^']*)'"
        foreach ($line in [IO.File]::ReadAllLines($download)) {
            $m = [regex]::Match($line, $pattern)
            if ($m.Success) {
                $gotVersion = $m.Groups[1].Value
                break
            }
        }
        if ($gotVersion -ne $newVersion) {
            $gotText = 'no version at all'
            if ($gotVersion) { $gotText = $gotVersion }
            Write-Warn "The downloaded partydrop.ps1 says it is $gotText, not $newVersion. Not updating."
            return $false
        }
        try {
            Copy-Item -LiteralPath $script:SelfPath -Destination $backup -Force
        }
        catch {
            Write-Warn "Could not keep a copy of the current script in pdd\, so not updating. ($($_.Exception.Message))"
            return $false
        }
        # PowerShell reads the whole script before running it and doesn't
        # keep the file open, so it can be overwritten while it runs.
        try {
            Copy-Item -LiteralPath $download -Destination $script:SelfPath -Force
        }
        catch {
            Write-Warn "Could not replace $($script:SelfPath). ($($_.Exception.Message))"
            try {
                Copy-Item -LiteralPath $backup -Destination $script:SelfPath -Force
            }
            catch {
                Write-Warn "Could not put the old script back either. The copy in $backup is the old version."
            }
            return $false
        }
    }
    finally {
        Remove-Item -LiteralPath $download -Force -ErrorAction SilentlyContinue
    }
    Write-Info "Updated $($script:SelfName) from $PdVersion to $newVersion. The old one is in pdd\$($script:SelfName).old. Starting the new one..."
    return $true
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
'@
# <<< copyparty.conf.in

# Written once to pdd\custom.conf when it does not exist, then left alone.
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
'@
# <<< custom.conf.in

# The launchers that exist next to pdd\.
function Get-LauncherName {
    $seen = @{}
    foreach ($name in @($script:SelfName, 'partydrop.sh', 'partydrop.ps1')) {
        if ($seen.ContainsKey($name)) { continue }
        $seen[$name] = $true
        if (Test-Path -LiteralPath (Join-Path $script:Root $name) -PathType Leaf) { $name }
    }
}

# Holds the launchers open while copyparty runs, so nothing can replace, rename
# or delete them. Hiding them isn't enough on its own: Windows also gives most
# long names a short one (PARTYD~1.PS1), which copyparty takes for another file.
function Lock-Launcher {
    if (-not $script:MaskOn) { return }
    foreach ($name in Get-LauncherName) {
        try {
            $script:HeldFiles.Add([IO.File]::Open((Join-Path $script:Root $name), 'Open', 'Read', 'Read'))
        }
        catch {
            throw "Could not lock $name against changes while the folder is shared. Close whatever has it open and try again. ($($_.Exception.Message))"
        }
    }
}

function Write-CopypartyConfig {
    $customFile = Join-Path $script:Pdd 'custom.conf'
    if (-not (Test-Path -LiteralPath $customFile)) {
        $customText = ($script:CustomTemplate -replace "`r`n", "`n") + "`n"
        [IO.File]::WriteAllText($customFile, $customText, $script:Utf8NoBom)
    }

    $siteLine = '# no tunnel'
    if ($script:TunnelUrl) { $siteLine = "site: $($script:TunnelUrl)/" }
    # 1 MiB upload requests through a tunnel; see the comment in the template.
    $uploadLine = "# no tunnel: copyparty's default upload request size"
    if ($script:TunnelUrl) { $uploadLine = 'u2sz: 1' }

    # Hides pdd\ and the launchers when they sit inside the shared folder. One
    # masking volume per launcher that exists: a volume pointing at a file
    # that does not exist would make copyparty create a folder by that name.
    $masks = New-Object System.Text.StringBuilder
    if ($script:MaskOn) {
        $prefix = $script:MaskPrefix
        # Windows has more than one spelling for a path. With xvol, copyparty
        # goes by where a file really is, so none of them gets past the masks.
        [void]$masks.Append("[global]`n  xvol`n`n")
        [void]$masks.Append("[/$($prefix)pdd]`n  .`n`n")
        foreach ($name in Get-LauncherName) {
            [void]$masks.Append("[/$prefix$name]`n  ../$name`n`n")
        }
    }
    # Relative to pdd\ for the script folder, as in 1.2.0.
    $shareLine = '..'
    if (-not $script:ShareIsRoot) { $shareLine = $script:Share }

    $text = ($script:ConfTemplate -replace "`r`n", "`n")
    $text = $text.Replace('@PORT@', [string]$script:PortNumber)
    $text = $text.Replace('@BIND@', $script:Bind)
    $text = $text.Replace('@USERNAME@', $script:AdminUser)
    $text = $text.Replace('@PASSWORD@', $script:AdminSecret)
    $text = $text.Replace('@SITE_LINE@', $siteLine)
    $text = $text.Replace('@UPLOAD_LINE@', $uploadLine)
    $text = $text.Replace('@MASK_LINES@', $masks.ToString())
    $text = $text.Replace('@SHARE@', $shareLine)
    if (-not $text.EndsWith("`n")) { $text += "`n" }
    # Out-File -Encoding utf8 in 5.1 would put a BOM in front of [global].
    [IO.File]::WriteAllText($script:ConfFile, $text, $script:Utf8NoBom)
}

function Invoke-Main {
    foreach ($dir in @($script:Pdd, $script:StateDir, $script:TmpDir)) {
        if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Force -Path $dir) }
    }
    Resolve-ShareFolder

    if (Invoke-SelfUpdate) {
        # The same parameters, -Path as a full path. -Update is left off: the
        # new copy skips its own update check.
        $params = @{}
        foreach ($key in $script:LaunchParams.Keys) {
            if ($key -ne 'Update') { $params[$key] = $script:LaunchParams[$key] }
        }
        if ($script:ShareGiven) { $params['Path'] = $script:Share }
        $env:PARTYDROP_JUST_UPDATED = '1'
        $global:LASTEXITCODE = 0
        & $script:SelfPath @params
        $script:ExitCode = $global:LASTEXITCODE
        return
    }

    foreach ($name in $script:EnvNames) {
        $script:SavedEnv[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }
    [Environment]::SetEnvironmentVariable('XDG_CONFIG_HOME', $script:StateDir, 'Process')
    [Environment]::SetEnvironmentVariable('APPDATA', $script:StateDir, 'Process')
    [Environment]::SetEnvironmentVariable('TEMP', $script:TmpDir, 'Process')
    [Environment]::SetEnvironmentVariable('TMP', $script:TmpDir, 'Process')

    Install-ReleaseBinary -Key 'copyparty' -Repo '9001/copyparty' -AssetName 'copyparty.exe' -Dest $script:CpBin
    Assert-PortFree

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
        # Again, since the question or the download may have taken a while.
        Assert-PortFree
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
        if (-not $reused) { Write-Warn 'No saved login in pdd\copyparty.conf to reuse, so making a new one.' }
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
    Lock-Launcher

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
    Write-Host "  Sharing: $($script:Share)" -ForegroundColor Yellow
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

    Push-Location -LiteralPath $script:Pdd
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
    foreach ($file in $script:HeldFiles) { $file.Dispose() }
}
exit $script:ExitCode
