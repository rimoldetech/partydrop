param([string]$Funcs,[string]$Work,[int]$FakePort)
Set-StrictMode -Version 3.0; $ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'
. "$PSScriptRoot\funcs.ps1" -Script $Funcs
$PdVersion='2.0.2'; $ApiBase="http://127.0.0.1:$FakePort"
$script:OfflineMode=$false; $script:Utf8NoBom = New-Object System.Text.UTF8Encoding $false
foreach ($have in $false,$true) { foreach ($c in 'ok','noassets','nullassets','emptyassets','nodigest','nulldigest','upper','sha512','baddigest','emptydigest','nullurl','nourl','nulltag','notag','case','nameless','array','html','empty','limit','missing') {
  Remove-Item -Recurse -Force $Work -ErrorAction SilentlyContinue; [void](New-Item -ItemType Directory $Work -Force)
  $script:VersionFile = Join-Path $Work 'versions.txt'; $dest = Join-Path $Work 'copyparty.exe'
  if ($have) { [IO.File]::WriteAllText($dest,'old'); Save-VersionTag 'copyparty' 'v1.0.0' }
  $r=''
  try { Install-ReleaseBinary -Key copyparty -Repo "$c/x" -AssetName 'copyparty.exe' -Dest $dest 6>&1 3>&1 | % { "$_" } | sv o; $r='ok' } catch { $r="THROW $($_.Exception.Message)"; $o='' }
  $sz = if (Test-Path $dest) { (Get-Item $dest).Length } else { '-' }
  "A have=$([int]$have) $c => $($r.Substring(0,[Math]::Min(170,$r.Length))) | size=$sz ver=$(Get-VersionTag copyparty) part=$(Test-Path "$dest.part") | $((($o) -join ' / ') -replace 'http\S+','URL')"
} }
$t = Get-Date; $ok = Invoke-VerifiedDownload -Url "http://127.0.0.1:$FakePort/dl/short" -Digest 'x' -OutFile (Join-Path $Work 'z.part') 3>&1 6>&1; "short body: $($ok -join ' ') $([int]((Get-Date)-$t).TotalSeconds)s left=$(Test-Path (Join-Path $Work 'z.part'))"
