#Requires -Version 5.1
# Load definitions only. No bootstrapper entry point, network, BITS service or installation.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$path = Join-Path (Split-Path -Parent $PSScriptRoot) 'src/picocrypt_ng_build_bootstrapper.ps1'
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$null,[ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
foreach ($fn in $ast.EndBlock.Statements) {
    if ($fn -is [System.Management.Automation.Language.FunctionDefinitionAst]) { . ([scriptblock]::Create($fn.Extent.Text)) }
}
function Assert-Rejected([scriptblock]$Action,[string]$Pattern) {
    try { & $Action } catch { if ($_.Exception.Message -match $Pattern) { return }; throw }
    throw "Expected an error matching $Pattern"
}
if ($ast.Extent.Text -match 'NSIS\.NSIS' -or (Get-Command Ensure-NSIS).Definition -match 'WinGet|Start-Process|Invoke-Native') {
    throw 'NSIS must never trigger system installation'
}
$base = Join-Path ([IO.Path]::GetTempPath()) ('NSIS test ' + [guid]::NewGuid().ToString('N'))
$script:temporaryPaths = [Collections.Generic.List[string]]::new()
foreach ($command in @('Invoke-CurlDownload','Receive-DownloadFile')) {
    $body = (Get-Command $command).Definition
    if ($body -match 'Mozilla/5\.0' -or $body -notmatch 'Picocrypt-NG-Build-Bootstrapper') {
        throw "Unexpected SourceForge user agent in $command"
    }
}
$script:requests = 0
$script:installed = ''
$NoInstall = $false
function Find-NSIS($Cached,$Pattern) {
    if ($script:installed) { return $script:installed }
    if ([IO.File]::Exists($Cached)) { return $Cached }
    return ''
}
function Capture($Exe,$Arguments) {
    if (-not [IO.File]::Exists($Exe) -or $Arguments[0] -ne '-VERSION') { throw 'Unexpected compiler probe' }
    return 'v3.97'
}
function Receive-DownloadFile([string]$Uri,[string]$Path,[int]$TimeoutSec,[switch]$SourceForge) {
    $script:requests++
    if (-not $SourceForge) { throw 'Expected SourceForge transport' }
    if (Test-Path -LiteralPath $Path) { throw 'Partial download was not removed' }
    if ($script:requests -eq 1) {
        [IO.File]::WriteAllText($Path,'Forbidden')
        throw 'HTTP 403'
    }
    if ($script:requests -eq 2) {
        if ($Uri -cne 'https://sourceforge.net/projects/nsis/files/NSIS%203/3.97/nsis-3.97.zip/download') { throw 'Wrong project URL' }
        [IO.File]::WriteAllText($Path,'<html>')
        return
    }
    if ($script:requests -eq 3 -and $Uri -cne 'https://netix.dl.sourceforge.net/project/nsis/NSIS%203/3.97/nsis-3.97.zip') {
        throw 'Wrong mirror URL'
    }
    [IO.File]::Copy($fixture,$Path)
}
try {
    $scripts = Join-Path $base '.github/scripts'
    $cache = Join-Path $base 'kit'
    $fixture = Join-Path $base 'fixture.zip'
    $inputDir = Join-Path $base 'input'
    $kit = Join-Path $inputDir 'nsis-3.97'
    [void][IO.Directory]::CreateDirectory($kit)
    [void][IO.Directory]::CreateDirectory($scripts)
    [IO.File]::WriteAllText((Join-Path $kit 'makensis.exe'),'fixture')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($inputDir,$fixture)
    $hash = (Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash
    $manifest = Join-Path $scripts 'install-nsis.ps1'
    $source = "https://downloads.sourceforge.net/project/nsis/NSIS%203/3.97/nsis-3.97.zip`n`$expectedHash = '$hash'"
    [IO.File]::WriteAllText($manifest,$source)
    $NoInstall = $true
    $script:installed = 'existing'
    if ((Ensure-NSIS $cache $base) -ne 'existing') { throw 'Local compiler ignored' }
    $script:installed = ''
    Assert-Rejected { Ensure-NSIS $cache $base } 'NoInstall'
    if ($script:requests -or (Test-Path -LiteralPath $cache)) { throw 'Unexpected provisioning' }
    $NoInstall = $false
    $result = Ensure-NSIS $cache $base
    if ($script:requests -ne 3 -or [IO.File]::ReadAllText($result) -ne 'fixture') { throw 'Portable download failed' }
    $NoInstall = $true
    if ((Ensure-NSIS $cache $base) -ne $result) { throw 'Warm cache ignored' }
    $NoInstall = $false
    Remove-Item -LiteralPath (Join-Path $cache 'NSIS-3.97') -Recurse -Force
    if ((Ensure-NSIS $cache $base) -ne $result -or $script:requests -ne 3) { throw 'ZIP was downloaded again' }
    [IO.File]::WriteAllText($manifest,$source.Replace($hash,('0' * 64)))
    $other = Join-Path $base 'other'
    Assert-Rejected { Ensure-NSIS $other $base } 'ZIP checksum mismatch'
    if ($script:requests -ne 4 -or (Test-Path -LiteralPath (Join-Path $other 'NSIS-3.97'))) { throw 'Hash failure ignored' }
    Write-Host 'PASS: NSIS HTTP 403 recovery, HTML rejection, reuse, NoInstall and integrity'
} finally {
    if (Test-Path -LiteralPath $base) { Remove-Item -LiteralPath $base -Recurse -Force }
}
