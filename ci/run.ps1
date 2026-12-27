# Console, path and API tests for partydrop.ps1. Prints one "R <id> ..." line per result.
param([string]$Shell = 'powershell', [string]$Only = '^(C8|P3|F2|N2)')
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$repo = Split-Path -Parent $PSScriptRoot
$T = 'C:\Rt'; $null = New-Item -ItemType Directory -Force -Path $T, "$T\bin", "$T\srv", "$T\mytemp"
function Res([string]$s) { Write-Host "R $s" }
function Sec([string]$s) { Write-Host "`n======== $s  [$((Get-Date).ToString('HH:mm:ss'))]" }
Res "env shell=$Shell $(& $Shell -NoProfile -Command '$PSVersionTable.PSVersion.ToString()') os=$([Environment]::OSVersion.Version) acp=$([Text.Encoding]::Default.WebName)"

# --- tools
$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo /target:exe "/out:$T\bin\winkeys.exe" "$PSScriptRoot\winkeys.cs"; & $csc /nologo /target:exe "/out:$T\bin\stub.exe" "$PSScriptRoot\stub.cs"
if (-not (Test-Path "$T\bin\stub.exe")) { throw 'compile failed' }
function Con { $o = & "$T\bin\winkeys.exe" @args 2>&1; return ($o -join "`n") }
# The real copyparty.exe, by direct URL so the API isn't needed.
curl.exe -sSfL -o "$T\bin\copyparty.exe" https://github.com/9001/copyparty/releases/download/v1.20.29/copyparty.exe
Res "copyparty size=$((Get-Item "$T\bin\copyparty.exe").Length)"
$TAG = 'v1.20.29'

# --- fake GitHub (tools/fake_github_api.py) and odd answers (ci/fake.py)
$web = 'http://127.0.0.1:8765'
function New-Release([string]$Set, [string]$RepoName, [string]$Tag, [string]$Asset, [string]$File) {
  $dir = "$T\srv\$Set\repos\$($RepoName.Replace('/','\'))\releases"; $null = New-Item -ItemType Directory -Force -Path $dir, "$T\srv\$Set\dl"
  Copy-Item $File "$T\srv\$Set\dl\$Asset" -Force
  $d = (Get-FileHash $File -Algorithm SHA256).Hash.ToLowerInvariant()
  [IO.File]::WriteAllText("$dir\latest", "{`"tag_name`":`"$Tag`",`"assets`":[{`"name`":`"$Asset`",`"digest`":`"sha256:$d`",`"browser_download_url`":`"$web/$Set/dl/$Asset`"}]}")
}
$newScript = "$T\bin\new.ps1"
[IO.File]::WriteAllText($newScript, ([IO.File]::ReadAllText("$repo\partydrop.ps1") -replace "(?m)^\`$PdVersion = '[^']*'", "`$`$PdVersion = '9.9.9'"))
foreach ($s in 'same', 'newcp', 'selfup') {
  if ($s -eq 'newcp') { New-Release $s '9001/copyparty' 'v99.0.0' 'copyparty.exe' "$T\bin\stub.exe" } else { New-Release $s '9001/copyparty' $TAG 'copyparty.exe' "$T\bin\copyparty.exe" }
  New-Release $s 'cloudflare/cloudflared' 'stub' 'cloudflared-windows-amd64.exe' "$T\bin\stub.exe"
  if ($s -eq 'selfup') { New-Release $s 'rimoldetech/partydrop' 'v9.9.9' 'partydrop.ps1' $newScript } else { New-Release $s 'rimoldetech/partydrop' 'v2.0.2' 'partydrop.ps1' "$repo\partydrop.ps1" }
}
[IO.File]::WriteAllText("$T\srv\feed-none", '[]')
[IO.File]::WriteAllText("$T\srv\feed-all", '[{"state":"published","severity":"high","vulnerabilities":[{"package":{"name":"copyparty"},"patched_versions":"99.0.0"}]}]')
$srv1 = Start-Process python -PassThru -WindowStyle Hidden -ArgumentList "`"$repo\tools\fake_github_api.py`"", "$T\srv", '8765' -RedirectStandardError "$T\srv1.log" -RedirectStandardOutput "$T\srv1.out"
$srv2 = Start-Process python -PassThru -WindowStyle Hidden -ArgumentList '-I', "`"$repo\ci\fake.py`"", '8799' -RedirectStandardError "$T\srv2.log" -RedirectStandardOutput "$T\srv2.out"

[IO.File]::WriteAllText("$T\stuck.ps1", ". '$PSScriptRoot\funcs.ps1' -Script '$repo\partydrop.ps1'; `$PdVersion='2.0.2'; `$ErrorActionPreference='Stop'; `$ProgressPreference='SilentlyContinue'; `$t=Get-Date; `$r=Invoke-VerifiedDownload -Url 'http://127.0.0.1:8799/dl/stall' -Digest 'x' -OutFile '$T\stuck.part' 3>&1; `"`$r after `$([int]((Get-Date)-`$t).TotalSeconds)s`"")
for ($i = 0; $i -lt 40; $i++) { if ((curl.exe -s -m 2 -o NUL -w '%{http_code}' http://127.0.0.1:8799/hdr) -eq '200') { break }; Start-Sleep -Milliseconds 500 }
$stuckAt = Get-Date; $stuck = Start-Process $Shell -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File $T\stuck.ps1" -RedirectStandardOutput "$T\stuck.out" -RedirectStandardError "$T\stuck.err"
# --- helpers
function New-Root([string]$Dir, [switch]$Empty, [string]$Feed = 'none') {
  $null = [IO.Directory]::CreateDirectory("$Dir\pdd"); [IO.File]::Copy("$repo\partydrop.ps1", "$Dir\partydrop.ps1", $true); [IO.File]::WriteAllText("$Dir\hello.txt", 'hello')
  [IO.File]::WriteAllText("$Dir\pdd\custom.conf", "[global]`n  vc-url: $web/feed-$Feed`n")
  if (-not $Empty) {
    [IO.File]::Copy("$T\bin\copyparty.exe", "$Dir\pdd\copyparty.exe", $true); [IO.File]::Copy("$T\bin\stub.exe", "$Dir\pdd\cloudflared.exe", $true)
    [IO.File]::WriteAllText("$Dir\pdd\versions.txt", "copyparty=$TAG`ncloudflared=stub`n")
  }
}
function Up([int]$Port, [int]$Sec = 40, [string]$H = '127.0.0.1') {
  $end = (Get-Date).AddSeconds($Sec)
  while ((Get-Date) -lt $end) { $c = curl.exe -s -m 3 -o NUL -w '%{http_code}' "http://${H}:$Port/"; if ($c -ne '000') { return $true }; Start-Sleep -Milliseconds 700 }
  return $false
}
function Procs([string]$Dir) {
  $l = @(Get-CimInstance Win32_Process -Filter "Name='copyparty.exe' OR Name='cloudflared.exe'" | Where-Object { $_.ExecutablePath -like "$Dir\*" -or $Dir -eq '*' })
  return "copyparty=$(@($l | ? Name -eq 'copyparty.exe').Count) cloudflared=$(@($l | ? Name -eq 'cloudflared.exe').Count)"
}
function KillAll { Get-Process copyparty, cloudflared -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Milliseconds 500 }
function Screen([int]$ConPid, [int]$Tail = 12) { $x = (Con screen $ConPid) -split "`n" | % { $_.TrimEnd() } | ? { $_ }; ($x | Select-Object -Last $Tail) | % { Write-Host "    | $_" } }
function WaitScreen([int]$ConPid, [string]$Text, [int]$Sec = 30) { $end = (Get-Date).AddSeconds($Sec); while ((Get-Date) -lt $end) { if ((Con screen $ConPid).Contains($Text)) { return $true }; Start-Sleep -Milliseconds 500 }; return $false }
function Open-Shell([string]$Dir) { $p = [int](Con spawn $Dir "$Shell -NoProfile -ExecutionPolicy Bypass -NoExit -Command `"Remove-Module PSReadLine -ErrorAction Ignore; Remove-Item env:XDG_CONFIG_HOME -ErrorAction Ignore; `$env:TEMP='$T\mytemp'; `$env:PARTYDROP_API_BASE='$web/same'; 'READY'`""); $null = WaitScreen $p 'READY'; Start-Sleep 1; return $p }
function Kill-Tree([int]$P) { taskkill.exe /f /t /pid $P 2>&1 | Out-Null; KillAll }
function Login([string]$Dir) { $m = [regex]::Match([IO.File]::ReadAllText("$Dir\pdd\copyparty.conf"), '(?m)^\[accounts\]\n  (\S+): (\S+)'); return "$($m.Groups[1].Value):$($m.Groups[2].Value)" }
function Code([string]$Dir, [int]$Port, [string]$Url) { return (curl.exe -s -m 8 -o NUL -w '%{http_code}' -u (Login $Dir) "http://127.0.0.1:$Port$Url") }
[IO.File]::WriteAllText("$T\snap.ps1", @'
param($Out)
$v = [ordered]@{}
foreach ($n in 'XDG_CONFIG_HOME','APPDATA','TEMP','TMP','PARTYDROP_JUST_UPDATED') { $v[$n] = if (Test-Path "env:$n") { "[$([Environment]::GetEnvironmentVariable($n))]" } else { 'unset' } }
$v.loc = (Get-Location).Path; $v.eap = "$global:ErrorActionPreference"; $v.tls = "$([Net.ServicePointManager]::SecurityProtocol)"; $v.outenc = [Console]::OutputEncoding.WebName
[IO.File]::WriteAllText($Out, (($v.GetEnumerator() | % { "$($_.Key)=$($_.Value)" }) -join ' '))
'@)
function Snap([int]$P, [string]$Id) { Remove-Item "$T\$Id.txt" -ErrorAction Ignore; $null = Con type $P "& $T\snap.ps1 $T\$Id.txt"; for ($i = 0; $i -lt 30 -and -not (Test-Path "$T\$Id.txt"); $i++) { Start-Sleep -Milliseconds 500 }; if (Test-Path "$T\$Id.txt") { Start-Sleep -Milliseconds 300; return [IO.File]::ReadAllText("$T\$Id.txt") }; return 'NO-PROMPT' }

function Case([string]$Name, [scriptblock]$Body) { if ($Name -notmatch $Only) { return }; Sec $Name; try { & $Body } catch { Res "$Name ERROR $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)" } finally { KillAll } }

Case 'C1 ctrl+c while serving, twice in one console' {
  $d = "$T\c1"; New-Root $d; $p = Open-Shell $d
  Res "C1 before $(Snap $p s1) $(Con mode $p)"
  foreach ($n in 1, 2) {
    $null = Con type $p '.\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port 5001'
    $u = Up 5001; Start-Sleep 2
    Res "C1.$n up=$u during $(Procs $d) $(Con mode $p) login-code=$(Code $d 5001 '/hello.txt')"
    if ($n -eq 1) { Get-Content "$d\pdd\cf.log" | Select-Object -First 1 | % { Res "C1 $_" } }
    $null = Con ctrlc $p; Start-Sleep 6
    Res "C1.$n after $(Snap $p "s2$n") $(Con mode $p) $(Procs $d) mei=$(@(Get-ChildItem "$d\pdd\tmp" -Filter '_MEI*').Count)"
  }
  Screen $p 14; Kill-Tree $p
}
Case 'C2 close the window while serving' {
  $d = "$T\c2"; New-Root $d; $p = Open-Shell $d
  $null = Con type $p '.\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port 5002'; $u = Up 5002; Start-Sleep 2
  $r = Con close $p; Start-Sleep 14
  Res "C2 up=$u $r shell-alive=$([bool](Get-Process -Id $p -ErrorAction SilentlyContinue)) $(Procs $d) mei=$(@(Get-ChildItem "$d\pdd\tmp" -Filter '_MEI*').Count)"
}
Case 'C3 the shell process is stopped' {
  $d = "$T\c3"; New-Root $d; $p = Open-Shell $d
  $null = Con type $p '.\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port 5003'; $u = Up 5003; Start-Sleep 2
  Stop-Process -Id $p -Force; Start-Sleep 5; Res "C3 up=$u $(Procs $d)"
}
Case 'C4 ctrl+c while waiting for the tunnel' {
  $d = "$T\c4"; New-Root $d; $p = Open-Shell $d
  $null = Con type $p '$env:STUB_CF="slow"'; $null = Con type $p '.\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port 5004'; $w = WaitScreen $p 'attempt 1 of 2'; Start-Sleep 3
  $a = Procs $d; $null = Con ctrlc $p; Start-Sleep 5
  Res "C4 waiting=$w during $a after $(Procs $d) $(Snap $p s4)"; Kill-Tree $p
}
Case 'C7 cloudflared stops after giving the URL' {
  $d = "$T\c7"; New-Root $d; $p = Open-Shell $d
  $null = Con type $p '$env:STUB_CF="die"'; $null = Con type $p '.\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port 5007'; $u = Up 5007
  Res "C7 up=$u $(Procs $d)"; ((Con screen $p) -split "`n") | ? { $_ -match 'Warning|URL:|attempt' } | Select-Object -First 5 | % { Write-Host "    | $($_.Trim())" }; Kill-Tree $p
}
Case 'C5 ctrl+c at the questions' {
  $d = "$T\c5"; New-Root $d; $p = Open-Shell $d
  $null = Con type $p '.\partydrop.ps1 -Offline -NoClipboard -Port 5005'; $w = WaitScreen $p 'Launch Cloudflare Tunnel?'
  $null = Con ctrlc $p; Start-Sleep 2; Res "C5.tunnel-question asked=$w $(Snap $p s5)"
  Kill-Tree $p
}
Case 'C6 ctrl+c with output through a pipe' {
  $d = "$T\c6"; New-Root $d; $p = Open-Shell $d
  $null = Con type $p '.\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port 5006 *>&1 | Tee-Object x.log'; $u = Up 5006; Start-Sleep 2
  $null = Con ctrlc $p; Start-Sleep 6; Res "C6 up=$u after $(Procs $d) $(Snap $p s6)"; Kill-Tree $p
}
Case 'P1 port already taken' {
  [IO.File]::WriteAllText("$T\hold.py", "import http.server,socketserver,sys`nclass H(http.server.BaseHTTPRequestHandler):`n  def do_GET(s): s.send_response(200); s.send_header('Content-Length','5'); s.end_headers(); s.wfile.write(b'OTHER')`n  def log_message(s,*a): pass`nclass S(socketserver.ThreadingTCPServer): allow_reuse_address=False`nS((sys.argv[1],int(sys.argv[2])),H).serve_forever()`n")
  $port = 5010
  foreach ($addr in '0.0.0.0', '127.0.0.1') {
    $port++; $d = "$T\p1-$port"; New-Root $d
    $h = Start-Process python -PassThru -WindowStyle Hidden -ArgumentList '-I', "$T\hold.py", $addr, $port; Start-Sleep 2
    $p = Open-Shell $d; $null = Con type $p ".\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port $port"; Start-Sleep 14
    $who = foreach ($x in "localhost", "127.0.0.1", "[::1]") { $b = (curl.exe -s -m 5 "http://${x}:$port/") -join ' '; if ($b -eq 'OTHER') { "$x=other" } elseif ($b -match 'partydrop') { "$x=partydrop" } else { "$x=none" } }
    Res "P1 held=$addr $($who -join ' ') $(Procs $d)"; Screen $p 9
    $null = Con type $p ''; Start-Sleep 4; Res "P1 held=$addr after-enter $(Procs $d)"; Screen $p 3
    Stop-Process -Id $h.Id -Force; Kill-Tree $p
  }
}
Case 'P2 two copies from one folder' {
  $d = "$T\p2"; New-Root $d; $a = Open-Shell $d; $b = Open-Shell $d
  $null = Con type $a '.\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port 5021'; $u = Up 5021; Start-Sleep 1
  $null = Con type $b '.\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port 5022'; Start-Sleep 15
  Res "P2 first-up=$u second-up=$(Up 5022 3) $(Procs $d)"; Write-Host '  second:'; Screen $b 16; Write-Host '  first:'; Screen $a 4
  Kill-Tree $a; Kill-Tree $b
  $a = Open-Shell $d; $b = Open-Shell $d
  $null = Con type $a '.\partydrop.ps1 -Offline -NoTunnel -NoClipboard -Port 5023'; $u = Up 5023
  $null = Con type $b "`$env:PARTYDROP_API_BASE='$web/newcp'"; $null = Con type $b '.\partydrop.ps1 -NoTunnel -NoClipboard -Port 5024'; Start-Sleep 12
  Res "P2 update while the first is running: first-up=$u part=$(Test-Path "$d\pdd\copyparty.exe.part") tags=$((Get-Content "$d\pdd\versions.txt") -join ',')"; Screen $b 5
  Kill-Tree $a; Kill-Tree $b
}
Case 'A1 stop for an advisory' {
  $d = "$T\a1"; New-Root $d -Feed all; $p = Open-Shell $d
  $null = Con type $p '.\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port 5031'; $w = WaitScreen $p 'Download the latest copyparty' 40
  $x = Procs $d; $null = Con type $p 'y'; Start-Sleep 5; Res "A1 asked=$w at-question $x after-yes(no newer) $(Procs $d)"; Screen $p 5
  $null = Con type $p ".\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port 5031; `"rc=`$LASTEXITCODE`""; $w = WaitScreen $p 'rc=' 1; Start-Sleep 14; $null = Con ctrlc $p; Start-Sleep 3
  Res "A1 ctrl+c at the question $(Procs $d) $(Snap $p a1)"; Screen $p 4; Kill-Tree $p
  # an exit code of 112 with the pwsh 7.4+ preference on
  $d = "$T\a2"; New-Root $d -Feed all; [IO.File]::Copy("$T\bin\stub.exe", "$d\pdd\copyparty.exe", $true)
  foreach ($pref in '$false', '$true') {
    $o = '' | & $Shell -NoProfile -ExecutionPolicy Bypass -Command "`$env:STUB_RC='112'; `$PSNativeCommandUseErrorActionPreference=$pref; & $d\partydrop.ps1 -Offline -NoTunnel -NoClipboard -Port 5032 *>&1 | Out-String; `"rc=`$LASTEXITCODE`"" 2>&1 | Out-String
    Res "A2 pref=$pref $((($o -split "`n") | ? { $_ -match 'stopped itself|Error:|rc=' } | % { $_.Trim().Substring(0,[Math]::Min(120,$_.Trim().Length)) }) -join ' / ')"
  }
}
Case 'U1 self-update in one console' {
  $d = "$T\u1"; New-Root $d; $null = New-Item -ItemType Directory -Force "$T\u1 out"; $p = Open-Shell $d
  Set-Content -Path "$d\partydrop.ps1" -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3"
  $null = Con type $p "`$env:PARTYDROP_API_BASE='$web/selfup'"; $null = Con type $p ".\partydrop.ps1 -NoTunnel -NoClipboard -Port 5041 -Path '$T\u1 out'"; $w = WaitScreen $p 'now? [Y/n]'
  $null = Con type $p 'y'; $u = Up 5041; Start-Sleep 1
  Res "U1 asked=$w up=$u new=$((Get-FileHash "$d\partydrop.ps1").Hash -eq (Get-FileHash $newScript).Hash) old=$(Test-Path "$d\pdd\partydrop.ps1.old") zone=$([bool](Get-Item "$d\partydrop.ps1" -Stream Zone.Identifier -ErrorAction SilentlyContinue))"; Screen $p 60
  $null = Con ctrlc $p; Start-Sleep 5; Res "U1 after $(Snap $p u1) $(Procs $d)"; Kill-Tree $p
  # the new copy can't start: what's left in the console
  $d = "$T\u2"; New-Root $d; $p = Open-Shell $d; $bad = "$T\bin\bad.ps1"
  [IO.File]::WriteAllText($bad, ([IO.File]::ReadAllText($newScript) -replace '\[switch\]\$NoClipboard,', '')); New-Release 'badup' '9001/copyparty' $TAG 'copyparty.exe' "$T\bin\copyparty.exe"; New-Release 'badup' 'rimoldetech/partydrop' 'v9.9.9' 'partydrop.ps1' $bad
  $null = Con type $p "`$env:PARTYDROP_API_BASE='$web/badup'"; $null = Con type $p '.\partydrop.ps1 -Update -NoTunnel -NoClipboard -Port 5042'; Start-Sleep 8
  Res "U2 $(Snap $p u2)"; Screen $p 6; Kill-Tree $p
}
Case 'F1 folder names, first run and serving' {
  $i = 0
  foreach ($name in 'plain dir', 'a [b]', "it's & co", 'fifty 50%% off', 'a$$b', "$([char]0x00DC)n$([char]0x00EF) $([char]0x65E5)$([char]0x672C)", '#hash', 'semi;colon,x', 'dots...x') {
    $i++; $d = "$T\f1\$name"; New-Root $d -Empty; $port = 5050 + $i; $log = "$T\f1-$i.log"
    $env:PARTYDROP_API_BASE = "$web/same"
    $c = [Management.Automation.WildcardPattern]::Escape('x')
    $psi = New-Object Diagnostics.ProcessStartInfo $Shell; $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$d\partydrop.ps1`" -Tunnel -NoClipboard -Port $port"; $psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $q = [Diagnostics.Process]::Start($psi); $q.StandardInput.Close(); $ot = $q.StandardOutput.ReadToEndAsync(); $et = $q.StandardError.ReadToEndAsync()
    $end = (Get-Date).AddSeconds(35); $u = $false; while (-not $u -and -not $q.HasExited -and (Get-Date) -lt $end) { $u = Up $port 1 }
    $code = if ($u) { Code $d $port '/hello.txt' } else { '-' }
    KillAll; if (-not $q.WaitForExit(9000)) { taskkill.exe /f /t /pid $q.Id 2>&1 | Out-Null }
    $txt = $ot.Result + $et.Result
    Res "F1 [$i] up=$u code=$code :: $(((($txt -split "`n") | ? { $_ -match 'Error|Warning|failed|Exception|old syntax' } | Select-Object -First 3 | % { $_.Trim().Substring(0,[Math]::Min(230,$_.Trim().Length)) })) -join ' // ')"
  }
}
Case 'S1 spellings of the shared folder' {
  $real = "$T\Long Folder Name One"; New-Root $real; $null = New-Item -ItemType Directory -Force "$real\Sub"
  cmd.exe /c "mklink /J `"$T\jn`" `"$real`"" | Out-Null; subst.exe Q: $real
  $s8 = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($real).ShortPath
  & $Shell -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\spell.ps1" -Script "$repo\partydrop.ps1" -Real $real -Short $s8 -Top $T | % { Res "S1 $_" }
  $k = 0
  foreach ($sp in $real, "$T\jn", 'Q:\', $s8, "\\localhost\C`$\Rt\Long Folder Name One", $real.ToUpper()) {
    $k++; $port = 5070 + $k; $env:PARTYDROP_API_BASE = "$web/same"
    $q = Start-Process $Shell -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$real\partydrop.ps1`" -Offline -NoTunnel -NoClipboard -Port $port -Path `"$sp`""
    $u = Up $port 30; Res "S2 [$k] up=$u a=$(Code $real $port '/hello.txt') b=$(Code $real $port '/pdd/versions.txt') c=$(Code $real $port '/partydrop.ps1')"; KillAll; $null = $q.WaitForExit(8000)
  }
  $env:PARTYDROP_API_BASE = "$web/same"; $k = 0
  foreach ($from in 'Q:\partydrop.ps1', "\\localhost\C`$\Rt\Long Folder Name One\partydrop.ps1", "$T\jn\partydrop.ps1", "$real\PARTYDROP.PS1") {
    $k++; $port = 5080 + $k; $q = Start-Process $Shell -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$from`" -Offline -NoTunnel -NoClipboard -Port $port" -RedirectStandardOutput "$T\s4.out" -RedirectStandardError "$T\s4.err"
    $u = Up $port 25; Res "S4 [$k] up=$u a=$(Code $real $port '/hello.txt') b=$(Code $real $port '/pdd/versions.txt') c=$(Code $real $port '/partydrop.ps1') $((Get-Content "$T\s4.out", "$T\s4.err" | ? { $_ -match 'Error|Exception' } | Select-Object -First 1))"; KillAll; $null = $q.WaitForExit(8000)
  }
  subst.exe Q: /d
}
Case 'S3 quoting of a trailing backslash' {
  $null = New-Item -ItemType Directory -Force "$T\My Share"
  $o = & $Shell -NoProfile -Command "powershell -NoProfile -ExecutionPolicy Bypass -File '$T\c1\partydrop.ps1' -Offline -NoTunnel -NoClipboard -Path '$T\My Share\' -Port 99999" 2>&1 | Out-String
  Res "S3 $(($o.Trim() -split "`n" | Select-Object -First 2) -join ' ')"
  cmd.exe /c "powershell -NoProfile -ExecutionPolicy Bypass -File $T\c1\partydrop.ps1 -Offline -NoTunnel -NoClipboard -Path `"$T\My Share\`" -Port 99999" 2>&1 | Select-Object -First 2 | % { Res "S3 cmd $_" }
}
Case 'N1 name variants' {
  $d = "$T\n1"; $null = New-Item -ItemType Directory -Force "$d\share", "$d\w"; [IO.File]::WriteAllText("$d\share\somelongname.txt", 'original'); [IO.File]::WriteAllText("$d\share\other.txt", 'other')
  [IO.File]::WriteAllText("$d\w\c.conf", "[global]`n  p: 5095`n  i: 127.0.0.1`n  usernames`n[accounts]`n  u: p`n[/]`n  ../share`n  accs:`n    A: u`n[/somelongname.txt]`n  ../share/somelongname.txt`n")
  $sn = (New-Object -ComObject Scripting.FileSystemObject).GetFile("$d\share\somelongname.txt").ShortName; Res "N1 short=$sn"
  $env:XDG_CONFIG_HOME = "$d\w"; $q = Start-Process "$T\bin\copyparty.exe" -PassThru -WindowStyle Hidden -WorkingDirectory "$d\w" -ArgumentList '-c', 'c.conf'; $u = Up 5095; $env:XDG_CONFIG_HOME = $null
  $env:CRED = 'u:p'; $j = 0
  foreach ($n in 'somelongname.txt', 'SOMELONGNAME.TXT', $sn, 'somelongname.txt.', 'somelongname.txt::$DATA') { $j++
    $o = (python -I "$PSScriptRoot\post.py" http://127.0.0.1:5095/ $n "v$j" true) -join ' ; '
    $ls = Get-ChildItem "$d\share"; $f = "$d\share\somelongname.txt"
    Res "N1 [$j] $(([regex]::Matches($o, '(handshake|chunk|final) \d+') | % { $_.Value }) -join ' ') n=$($ls.Count) t=$(if (Test-Path $f) { [IO.File]::ReadAllText($f).Length } else { '-' })" }
}
Case 'C8 ctrl+c with the output sent elsewhere' {
  $k = 0
  foreach ($tail in '| Tee-Object x.log', '> x.log', '*> x.log') { $k++; $d = "$T\c8-$k"; New-Root $d; $p = Open-Shell $d; $port = 5100 + $k
    $null = Con type $p ".\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port $port $tail"; $u = Up $port; Start-Sleep 2
    $null = Con ctrlc $p; Start-Sleep 7; Res "C8 [$k] up=$u after $(Procs $d) $(Snap $p "c8$k")"; Kill-Tree $p }
}
Case 'P3 port taken on IPv6' {
  [IO.File]::WriteAllText("$T\hold6.py", "import http.server,socketserver,socket,sys`nclass H(http.server.BaseHTTPRequestHandler):`n  def do_GET(s): s.send_response(200); s.send_header('Content-Length','5'); s.end_headers(); s.wfile.write(b'OTHER')`n  def log_message(s,*a): pass`nclass S(socketserver.ThreadingTCPServer):`n  allow_reuse_address=False`n  address_family=socket.AF_INET6`nS((sys.argv[1],int(sys.argv[2])),H).serve_forever()`n")
  $port = 5110
  foreach ($addr in '::', '::1') { $port++; $d = "$T\p3-$port"; New-Root $d
    $h = Start-Process python -PassThru -WindowStyle Hidden -ArgumentList '-I', "$T\hold6.py", $addr, $port; Start-Sleep 2
    $p = Open-Shell $d; $null = Con type $p ".\partydrop.ps1 -Offline -Tunnel -NoClipboard -Port $port"; Start-Sleep 14
    $who = foreach ($x in 'localhost', '127.0.0.1', '[::1]') { $b = (curl.exe -s -m 5 "http://${x}:$port/") -join ' '; if ($b -eq 'OTHER') { "$x=other" } elseif ($b) { "$x=copyparty" } else { "$x=none" } }
    Res "P3 held=$addr $($who -join ' ') $(Procs $d)"; Screen $p 4; $null = Con type $p ''; Start-Sleep 4; Res "P3 held=$addr after-enter $(Procs $d)"
    Stop-Process -Id $h.Id -Force; Kill-Tree $p }
}
Case 'F2 brackets, everything already downloaded' {
  $d = "$T\f2 [b]"; New-Root $d
  $o = '' | & $Shell -NoProfile -ExecutionPolicy Bypass -File "$d\partydrop.ps1" -Offline -Tunnel -NoClipboard -Port 5120 2>&1 | Out-String
  Res "F2 rc=$LASTEXITCODE $((($o -split "`n") | ? { $_ -match 'Error|Warning' } | Select-Object -First 2 | % { $_.Trim() }) -join ' // ')"
}
Case 'N2 open file' {
  $k = 0
  foreach ($hold in $false, $true) { $k++; $d = "$T\n2-$k"; $port = 5130 + $k; $null = New-Item -ItemType Directory -Force "$d\share", "$d\w"; $f = "$d\share\somelongname.txt"; [IO.File]::WriteAllText($f, 'original')
    [IO.File]::WriteAllText("$d\w\c.conf", "[global]`n  p: $port`n  i: 127.0.0.1`n  usernames`n[accounts]`n  u: p`n[/]`n  ../share`n  accs:`n    A: u`n[/somelongname.txt]`n  ../share/somelongname.txt`n")
    $env:XDG_CONFIG_HOME = "$d\w"; $q = Start-Process "$T\bin\copyparty.exe" -PassThru -WindowStyle Hidden -WorkingDirectory "$d\w" -ArgumentList '-c', 'c.conf'; $u = Up $port; $env:XDG_CONFIG_HOME = $null
    $lk = $null; if ($hold) { $lk = [IO.File]::Open($f, 'Open', 'Read', 'Read') }
    $env:CRED = 'u:p'; $sn = (New-Object -ComObject Scripting.FileSystemObject).GetFile($f).ShortName
    $o = (python -I "$PSScriptRoot\post.py" "http://127.0.0.1:$port/" $sn 'v1' true) -join ' ; '
    if ($lk) { $lk.Dispose() }
    Res "N2 [$k] up=$u $(([regex]::Matches($o, '(handshake|chunk|final) \d+') | % { $_.Value }) -join ' ') n=$(@(Get-ChildItem "$d\share" -File).Count) t=$(if (Test-Path $f) { [IO.File]::ReadAllText($f).Length } else { '-' })"; KillAll }
}
Case 'G1 API answers' {
  & $Shell -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\api-run.ps1" -Script "$repo\partydrop.ps1" -Work "$T\api" -FakePort 8799 | % { Write-Host "  $_" }
}
Case 'D1 default permissions of a new folder' { Res "D1 $((Get-Acl "$T\c1\pdd").Sddl)" }
$left = 345 - ((Get-Date) - $stuckAt).TotalSeconds; if ($left -gt 0 -and -not $stuck.HasExited) { Start-Sleep -Seconds $left }
Res "D2 stuck download: finished=$($stuck.HasExited) after=$([int]((Get-Date) - $stuckAt).TotalSeconds)s $((Get-Content "$T\stuck.out", "$T\stuck.err" -ErrorAction SilentlyContinue) -join ' ')"
Stop-Process -Id $stuck.Id -Force -ErrorAction SilentlyContinue
Stop-Process -Id $srv1.Id, $srv2.Id -Force -ErrorAction SilentlyContinue
$global:LASTEXITCODE = 0
