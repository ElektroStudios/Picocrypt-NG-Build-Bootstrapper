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
$root = Join-Path ([IO.Path]::GetTempPath()) ('Nueva carpeta ' + [guid]::NewGuid().ToString('N'))
$script:temporaryPaths = New-Object System.Collections.Generic.List[string]
$oldPath = $env:PATH
$oldCC = $env:CC
$NoInstall = $false
$script:ProgressGap = $false
try {
    $old = Join-Path $root 'MinGW-winlibs-x86_64-posix-seh-gcc-15.2.0-mingw-w64ucrt-14.0.0-r7-000000000000'
    $bin = Join-Path $old 'mingw64/bin'
    [void][IO.Directory]::CreateDirectory($bin)
    [IO.File]::WriteAllText((Join-Path $bin 'gcc.exe'),'fixture')
    function Invoke-Native($Executable,$Arguments,$WorkingDirectory) {
        if ($Executable -like '*gcc.exe') {
            if ($script:failure -eq 'headers') { throw 'corecrt_wstdlib.h missing' }
            $c = Get-Content -LiteralPath (Join-Path $WorkingDirectory 'check.c') -Raw
            if ($c -notmatch 'stdlib.h' -or $c -notmatch 'windows.h' -or $c -notmatch 'string.h') { throw 'Probe does not cover CRT and Windows headers' }
            [IO.File]::WriteAllText((Join-Path $WorkingDirectory 'check.o'),'fixture')
        } else {
            if (($Arguments -join ' ') -ne 'build runtime/cgo') { throw 'Incorrect Go probe' }
            if ($script:failure -eq 'cgo') { throw 'CGO failure' }
        }
    }
    foreach ($case in @('headers','cgo','success')) {
        $script:failure = $case
        $result = Test-MingwBuild $bin (Join-Path $root 'go.exe') $root $root
        if ($result -ne ($case -eq 'success')) { throw "Probe result: $case" }
        if ($env:PATH -cne $oldPath -or $env:CC -cne $oldCC) { throw 'Probe leaked compiler settings' }
        if (Get-ChildItem -LiteralPath $root -Force -Filter '.cc-*') { throw 'Probe left temporary files' }
    }

    $assetName = 'winlibs-x86_64-posix-seh-gcc-15.2.0-mingw-w64ucrt-14.0.0-r7.zip'
    $downloads = Join-Path $root 'downloads'
    [void][IO.Directory]::CreateDirectory($downloads)
    $zip = Join-Path $downloads 'temp.zip'
    [IO.File]::WriteAllText($zip,'fixture')
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::Move($zip,(Join-Path $downloads "$hash-$assetName"))
    $script:catalogCalls = 0
    function Invoke-RestMethod {
        $script:catalogCalls++
        $asset = [pscustomobject]@{ name=$assetName; digest="sha256:$hash"; browser_download_url="https://github.com/brechtsanders/winlibs_mingw/releases/download/test/$assetName" }
        [pscustomobject]@{ draft=$false; prerelease=$false; body=''; assets=@($asset) }
    }
    function Step($Message) {}
    function Receive-DownloadFile { throw 'Unexpected network download' }
    function Test-Mingw($Directory) { return (Test-Path -LiteralPath (Join-Path $Directory 'gcc.exe') -PathType Leaf -ErrorAction SilentlyContinue) }
    function Extract-VerifiedZip($Archive,$Destination) {
        $dir = Join-Path $Destination 'mingw64/bin'
        [void][IO.Directory]::CreateDirectory($dir)
        [IO.File]::WriteAllText((Join-Path $dir 'gcc.exe'),'fixture')
    }
    $expected = Join-Path $root ('MinGW-' + $hash.Substring(0,16) + '/mingw64/bin')
    function Test-MingwBuild($Directory) { return ($Directory -eq $expected) }
    foreach ($pass in 1,2) {
        $selected = Ensure-Mingw $root '15.2.0' '2.46.0.20260210' 'go.exe' $root
        if ($selected -ne $expected -or $script:catalogCalls -ne 1) { throw 'Incorrect final path or repeated lookup' }
    }
    if (-not (Test-Path -LiteralPath $bin)) { throw 'Original cache was removed' }
    Write-Host 'PASS: header and CGO failures, final-path validation, verified ZIP reuse and warm cache'
} finally {
    $env:PATH = $oldPath
    $env:CC = $oldCC
    Remove-Item -LiteralPath $root -Recurse -Force
}
