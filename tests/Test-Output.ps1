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
$root = Join-Path ([IO.Path]::GetTempPath()) ('publish-' + [guid]::NewGuid().ToString('N'))
$dest = Join-Path $root 'output'
try {
    $checkout = Join-Path $root 'checkout'
    [void][IO.Directory]::CreateDirectory($checkout)
    $local = Resolve-BuildOutput $checkout $root $false ''
    if (-not $local.InCheckout -or $local.Path -ne (Join-Path $checkout 'src')) { throw 'Wrong checkout output' }
    $managed = Resolve-BuildOutput $checkout $root $true ''
    if ($managed.InCheckout -or $managed.Path -ne (Join-Path $root 'Picocrypt-NG-build')) { throw 'Wrong standalone output' }
    foreach ($mode in @($true,$false)) {
        $custom = Resolve-BuildOutput $checkout $root $mode $dest
        if ($custom.InCheckout -or $custom.Path -ne $dest) { throw 'Ignored -DistDir' }
    }
    if ($local.History -ne (Join-Path $root 'Picocrypt-NG-build')) { throw 'History is not beside the checkout' }
    $dest = $local.Path
    $stage = Join-Path $local.History '.stage'
    [void][IO.Directory]::CreateDirectory($dest)
    [void][IO.Directory]::CreateDirectory($stage)
    $git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($git) {
        & $git.Source -C $checkout init -q
        if ($LASTEXITCODE) { throw 'git init failed' }
        [IO.File]::WriteAllText((Join-Path $checkout '.gitignore'),"*.exe`n")
    }
    [IO.File]::WriteAllText((Join-Path $stage 'build-info.txt'),'report')
    [IO.File]::WriteAllText((Join-Path $dest 'keep.txt'),'keep')
    [IO.File]::WriteAllText((Join-Path $dest 'app.exe'),'old')
    [IO.File]::WriteAllText((Join-Path $stage 'app.exe'),'new')
    $setup = Join-Path $checkout 'dist/windows'
    [IO.File]::WriteAllText((Join-Path $stage 'Picocrypt-NG-Setup.exe'),'setup')
    if ($git) { $before = @(& $git.Source -C $checkout status --porcelain --untracked-files=all) }
    Publish-CheckoutFiles $stage $dest $setup
    if ([IO.File]::ReadAllText((Join-Path $setup 'Picocrypt-NG-Setup.exe')) -ne 'setup') { throw 'Incorrect NSIS location' }
    if ($git) {
        $after = @(& $git.Source -C $checkout status --porcelain --untracked-files=all)
        if ($LASTEXITCODE -or ($before -join "`n") -cne ($after -join "`n")) { throw "Git status changed: $after" }
    }
    $runs = @(Get-ChildItem -LiteralPath $local.History -Directory | Where-Object { $_.Name -match '^\d{4}∕\d{2}∕\d{2} \d{2}∶\d{2}∶\d{2}(?: \(\d+\))?$' })
    if ($runs.Count -ne 1 -or [IO.File]::ReadAllText((Join-Path $runs[0].FullName 'build-info.txt')) -ne 'report') { throw 'Missing external manifest' }
    if (Test-Path -LiteralPath (Join-Path $dest 'build-info.txt')) { throw 'Manifest leaked into source' }
    $prior = @(Get-ChildItem -LiteralPath $runs[0].FullName -Directory -Filter 'previous')
    if ($prior.Count -ne 1 -or [IO.File]::ReadAllText((Join-Path $prior[0].FullName 'app.exe')) -ne 'old' -or
        [IO.File]::ReadAllText((Join-Path $dest 'app.exe')) -ne 'new' -or
        [IO.File]::ReadAllText((Join-Path $dest 'keep.txt')) -ne 'keep') { throw 'Publication lost files' }
    [IO.File]::WriteAllText((Join-Path $stage 'build-info.txt'),'next report')
    [IO.File]::WriteAllText((Join-Path $stage 'app.exe'),'next')
    [void][IO.Directory]::CreateDirectory((Join-Path $stage 'keep.txt'))
    Assert-Rejected { Publish-CheckoutFiles $stage $dest } 'Incompatible output'
    if ([IO.File]::ReadAllText((Join-Path $dest 'app.exe')) -ne 'new') { throw 'Rollback failed' }
    Write-Host 'PASS: checkout publication, collisions and rollback'
} finally { Remove-Item -LiteralPath $root -Recurse -Force }
