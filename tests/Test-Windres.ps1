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
$bin = Join-Path $root 'WinLibs kit/mingw64/bin'
$resources = Join-Path $root 'Picocrypt-NG/dist/windows'
$output = Join-Path $root 'resource output/resources.syso'
$oldPath = $env:PATH
$oldCC = $env:CC
try {
    foreach ($dir in @($bin,$resources,(Split-Path -Parent $output))) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    $gcc = Join-Path $bin 'gcc.exe'
    [IO.File]::WriteAllText($gcc,'fixture')
    if ([IO.Path]::DirectorySeparatorChar -eq '/') { & chmod +x $gcc }
    Set-BuildCompiler $bin (Join-Path $root 'Go kit/bin')
    if ($env:CC -cne 'gcc.exe' -or $env:PATH.Split([IO.Path]::PathSeparator)[0] -ne $bin) { throw 'Incorrect CGO compiler' }
    function Invoke-Native([string] $Executable, [string[]] $Arguments, [string] $WorkingDirectory) {
        $expected = @('--input','gui_resources.rc','--output',$output,'--output-format=coff','--target=pe-x86-64',
            '--preprocessor=gcc.exe','--preprocessor-arg=-E','--preprocessor-arg=-xc','--preprocessor-arg=-DRC_INVOKED')
        if ($Executable -ne (Join-Path $bin 'windres.exe') -or $WorkingDirectory -ne $resources -or
            ($Arguments -join '|') -cne ($expected -join '|')) { throw 'Incorrect windres arguments' }
        [IO.File]::WriteAllText($output,'fixture')
    }
    Invoke-ResourceCompiler $bin $resources $output
    [IO.File]::WriteAllText((Join-Path $resources 'gcc.exe'),'unexpected')
    Assert-Rejected { Invoke-ResourceCompiler $bin $resources $output } 'Unexpected gcc'
    Write-Host 'PASS: compiler selection, paths with spaces, individual arguments and compiler shadowing'
} finally {
    $env:PATH = $oldPath
    $env:CC = $oldCC
    Remove-Item -LiteralPath $root -Recurse -Force
}
