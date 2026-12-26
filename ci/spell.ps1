param([string]$Script, [string]$Real, [string]$Short, [string]$Top)
. "$PSScriptRoot\funcs.ps1" -Script $Script
Set-StrictMode -Version 3.0; $ErrorActionPreference = 'Stop'
function Try-One([string]$Id, [string]$Root, [string]$Arg) {
  $script:Root = $Root; $script:ShareGiven = $true; $script:ShareArg = $Arg; $script:Share = $Root; $script:ShareIsRoot = $true; $script:MaskOn = $true; $script:MaskPrefix = ''
  try { Resolve-ShareFolder; "[$Id] m=$([int]$script:MaskOn) r=$([int]$script:ShareIsRoot) p=$($script:MaskPrefix) share=$($script:Share)" } catch { "[$Id] refused: $($_.Exception.Message.Substring(0,[Math]::Min(110,$_.Exception.Message.Length)))" }
}
Set-Location -LiteralPath $Top
Try-One 1 $Real $Real; Try-One 2 $Real "$Real\"; Try-One 3 $Real $Real.ToLower(); Try-One 4 $Real "$Real."; Try-One 5 $Real "$Real "; Try-One 6 $Real ($Real -replace '\\', '/')
Try-One 7 $Real $Short; Try-One 8 $Real "\\?\$Real"; Try-One 9 $Real "$Top\jn"; Try-One 10 $Real 'Q:\'; Try-One 11 $Real 'Q:'; Try-One 12 $Real "\\localhost\C`$\Rt\Long Folder Name One"
Try-One 13 $Real "$Real\pdd"; Try-One 14 $Real "$Real\pdd."; Try-One 15 $Real "$Top\jn\pdd"; Try-One 16 $Real "$Real\Sub"; Try-One 17 $Real $Top; Try-One 18 $Real '.'; Try-One 19 $Real 'C:\'
Try-One 20 $Short $Real; Try-One 21 $Short $Top; Try-One 22 "$Top\jn" $Real; Try-One 23 'Q:\' $Real; Try-One 24 $Real.ToUpper() $Top
Try-One 25 $Real 'HKLM:\SOFTWARE'; Try-One 26 $Real "$Real\hello.txt"; Try-One 27 $Real 'C:'; Try-One 28 $Real "$Top\Long*"
Set-Location -LiteralPath $Real; Try-One 29 $Real 'Sub'; Try-One 30 $Real '.'
$null = New-PSDrive -Name T -PSProvider FileSystem -Root $Real; Try-One 31 $Real 'T:\'
$long = "$Top\" + ((1..6 | ForEach-Object { 'n' * 60 }) -join '\'); $null = [IO.Directory]::CreateDirectory("\\?\$long"); Try-One 32 $Real $long
