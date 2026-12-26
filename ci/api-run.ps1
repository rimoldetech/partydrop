param([string]$Script, [string]$Work, [int]$FakePort)
$ErrorActionPreference = 'Stop'
& "$PSScriptRoot\api.ps1" -Funcs $Script -Work $Work -FakePort $FakePort
$h = @{ Authorization = 'Bearer test' }
$r = Invoke-RestMethod -Uri "http://127.0.0.1:$FakePort/repos/redir/x/releases/latest" -Headers $h -UserAgent 'x' -UseBasicParsing
"redirect: headers seen after it: $(($r.PSObject.Properties.Name | Sort-Object) -join ',')"
