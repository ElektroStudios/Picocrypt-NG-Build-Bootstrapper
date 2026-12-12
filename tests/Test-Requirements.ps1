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
$root = Join-Path ([IO.Path]::GetTempPath()) ('go-' + [guid]::NewGuid().ToString('N'))
try {
    foreach ($rel in @('.github/actions/build-windows','.github/scripts','src')) { [void][IO.Directory]::CreateDirectory((Join-Path $root $rel)) }
    [IO.File]::WriteAllText("$root/src/go.mod","go 1.24`ntoolchain go1.25.0")
    $action = "$root/.github/actions/build-windows/action.yml"
    [IO.File]::WriteAllText($action,'go-version: 1.25.3')
    if ((Get-RequiredGoVersion $root) -ne '1.25.3') { throw 'Wrong Go pin' }
    [IO.File]::WriteAllText($action,'go-version: 1.24.1')
    Assert-Rejected { Get-RequiredGoVersion $root } 'below'
    $tool = "$root/.github/scripts/build-windows-gui.ps1"
    [IO.File]::WriteAllText($tool,"`$gccVersion -ne '14.3.0'`n`$binutilsVersion = '2.40.1'")
    $req = Read-ResourceRequirements $root
    if ($req.GCC -ne '14.3.0' -or $req.Binutils -ne '2.40.1') { throw 'Unexpected compiler pins' }
    Write-Host 'PASS: Go minimum, toolchain and exact compiler requirements'
} finally { Remove-Item -LiteralPath $root -Recurse -Force }
