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
$script:answers = [Collections.Generic.Queue[string]]::new()
function Read-Host([string] $Prompt) { return $script:answers.Dequeue() }
foreach ($answer in @('', '6', ' 4 ', '5', '3', '2', '1', '0')) { $script:answers.Enqueue($answer) }
foreach ($expected in 'Installer','All','Both','CLI','GUI','Exit') {
    if ((Select-BuildTarget) -cne $expected) { throw "Menu mapping failed for $expected" }
}
$targetParam = (Get-Command $path).Parameters['Targets']
$valid = $targetParam.Attributes | Where-Object { $_ -is [Management.Automation.ValidateSetAttribute] }
if ('Installer' -notin $valid.ValidValues -or 'Target' -notin $targetParam.Aliases) { throw 'Target contract changed' }

# Stub external tools. Exercise real NSIS input staging, restoration, validation and publication.
function New-FixtureExe($File,$Size) {
    $stream = [IO.File]::Create($File)
    try { $stream.WriteByte(77); $stream.WriteByte(90); $stream.SetLength($Size) }
    finally { $stream.Dispose() }
}
function Build-GUI($Root,$Go,$MingwBin,$Output,$Version) { New-FixtureExe $Output 4096 }
function Build-CLI($Root,$Go,$Output) { New-FixtureExe $Output 2048 }
function Capture { 'fixture' }
function Find-Exe { return $null }
function Invoke-Native($Executable,$Arguments,$WorkingDirectory) {
    if ($Executable -eq 'upx') {
        if ($Arguments[0] -ne '--lzma') { throw 'Wrong UPX flags' }
        [IO.File]::AppendAllText($Arguments[1],'compressed')
        return
    }
    if ($Executable -ne 'makensis') { throw 'Unexpected native call' }
    foreach ($name in 'Picocrypt-NG-portable.exe','Picocrypt-NG-cli.exe') {
        $file = Join-Path $WorkingDirectory "src/$name"
        if (-not [IO.File]::ReadAllText($file).StartsWith('MZ')) { throw 'Missing NSIS input' }
        if ([IO.File]::ReadAllText($file).EndsWith('compressed') -ne $Compress) { throw 'Wrong NSIS input compression' }
    }
    New-FixtureExe (Join-Path $WorkingDirectory 'dist/windows/Picocrypt-NG-Setup.exe') 1MB
    if ($script:failSetup) { throw 'Simulated NSIS failure' }
}
$base = Join-Path ([IO.Path]::GetTempPath()) ('Picocrypt (1) ' + [guid]::NewGuid().ToString('N'))
$source = Join-Path $base 'source'
$script:cacheRoot = Join-Path $base 'cache'
$script:temporaryPaths = [Collections.Generic.List[string]]::new()
$script:failSetup = $false
$windows = Join-Path $source 'dist/windows'
$setup = 'Picocrypt-NG-Setup.exe'
$portable = 'Picocrypt-NG-portable.exe'
$cliName = 'Picocrypt-NG-cli.exe'
$history = Join-Path $base 'history'
try {
    foreach ($dir in $windows,(Join-Path $source 'src'),$script:cacheRoot,$history) { [void][IO.Directory]::CreateDirectory($dir) }
    $originals = @((Join-Path $source "src/$portable"),(Join-Path $source "src/$cliName"),(Join-Path $windows $setup))
    foreach ($file in $originals) { [IO.File]::WriteAllText($file,"original $file") }
    $cases = [ordered]@{ GUI=@($portable); CLI=@($cliName); Both=@($portable,$cliName); All=@($portable,$cliName,$setup); Installer=@($setup) }
    foreach ($target in @($cases.Keys) + @('iNsTaLlEr','failure')) {
        $checkoutOutput = $target -ceq 'iNsTaLlEr'
        $script:failSetup = $target -eq 'failure'
        $Compress = $target -ceq 'Installer'
        $upx = if ($Compress) { 'upx' } else { '' }
        $stage = New-StagingPath $history '.staging-'
        [void][IO.Directory]::CreateDirectory($stage)
        if ($script:failSetup) {
            $before = (Get-FileHash -LiteralPath $originals[2]).Hash
            Assert-Rejected { Invoke-TargetBuild Installer $source $stage 1 go gcc makensis '' } 'Simulated NSIS failure'
            if ([IO.Directory]::GetFiles($stage).Length -or ($before -ne (Get-FileHash -LiteralPath $originals[2]).Hash)) { throw 'Setup failure leaked output' }
        } else {
            Invoke-TargetBuild $target $source $stage 1 go gcc makensis $upx
            foreach ($file in $originals) {
                if ([IO.File]::ReadAllText($file) -cne "original $file") { throw "Lost original $file" }
            }
            $final = if ($checkoutOutput) { $windows } else { Join-Path $base $target }
            Publish-Build $source $stage $final 1 go (Join-Path $base 'gcc.exe') $target
            $names = [IO.Directory]::GetFiles($final,'*.exe') | ForEach-Object { [IO.Path]::GetFileName($_) }
            if (Compare-Object $cases[$target] @($names)) { throw "Incorrect publication for $target" }
            $report = if ($checkoutOutput) { (Get-ChildItem -LiteralPath $history -Recurse -Filter 'build-info.txt').FullName } else { Join-Path $final 'build-info.txt' }
            $manifest = [IO.File]::ReadAllText($report)
            if ($target -eq 'Installer' -and ($manifest.Contains($portable) -or $manifest.Contains($cliName) -or -not $manifest.Contains($setup))) { throw 'Incorrect setup manifest' }
        }
        foreach ($file in $originals[0..1]) {
            if ([IO.File]::ReadAllText($file) -cne "original $file") { throw 'Source executable overwritten' }
        }
        if ([IO.Directory]::GetDirectories($history,'.work-*').Length) { throw 'Private installer inputs leaked' }
    }
    # Repeat with no prior GUI or CLI in the checkout.
    foreach ($file in $originals) { [IO.File]::Delete($file) }
    $script:failSetup = $false
    $stage = New-StagingPath $history '.staging-'
    [void][IO.Directory]::CreateDirectory($stage)
    Invoke-TargetBuild Installer $source $stage 1 go gcc makensis ''
    foreach ($file in $originals) {
        if ([IO.File]::Exists($file)) { throw "Temporary file leaked into checkout: $file" }
    }
    if ([IO.Directory]::GetFiles($stage).Length -ne 1 -or
        -not [IO.File]::Exists((Join-Path $stage $setup))) { throw 'Expected only the installer' }
    Write-Host 'PASS: target selection, packaging, compression, restoration and output isolation'
} finally { Remove-OwnedTree $base }
