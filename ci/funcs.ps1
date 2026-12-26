# Dot-source to define partydrop.ps1's functions without running it.
param([string]$Script)
$fdAst = [System.Management.Automation.Language.Parser]::ParseFile($Script, [ref]$null, [ref]$null)
. ([scriptblock]::Create((($fdAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false) | ForEach-Object { $_.Extent.Text }) -join "`n`n")))
