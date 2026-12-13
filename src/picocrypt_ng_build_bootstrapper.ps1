<#PSScriptInfo
.VERSION 1.1
#>

# Copyright 2026 ElektroStudios

# SPDX-License-Identifier: MIT

#Requires -Version 5.1

<#
.SYNOPSIS
    Acquires, builds and packages Picocrypt NG for Windows.
.DESCRIPTION
    Standalone Windows PowerShell 5.1 bootstrapper. Clones official sources or
    builds an existing checkout, provisions an isolated Go/MinGW toolchain when
    needed, and publishes validated binaries to the selected destination.
    Reuses compatible installed tools and cached dependencies before provisioning.
.PARAMETER RepoDir
    Existing Picocrypt NG checkout. It is not updated or switched.
.PARAMETER BaseDir
    Toolchain cache directory. Defaults to Picocrypt-NG-toolchain beside the source checkout.
.PARAMETER DistDir
    External timestamped output parent. Standalone default: Picocrypt-NG-build.
    Existing checkout default: src/. The installer goes to dist/windows/.
.PARAMETER Targets
    GUI, CLI, Both, Installer or All. All publishes both applications and the setup EXE.
    Installer builds both applications as temporary NSIS inputs and publishes only the setup EXE.
    Omit for interactive selection; -Target is an alias.
.PARAMETER UpdateSource
    Fast-forward only a clean standalone clone from the official main branch.
.PARAMETER NoInstall
    Reject missing build tools instead of downloading or installing them.
.PARAMETER AssumeYes
    Skip the initial confirmation. Requires an explicit -Targets value.
.PARAMETER NoPause
    Do not pause at the end when running interactively.
.PARAMETER Compress
    Optionally compress GUI and CLI with the upstream-pinned UPX version.
#>
[CmdletBinding()]
param(
    [string] $RepoDir = '',
    [string] $BaseDir = '',
    [string] $DistDir = '',
    [Alias('Target')]
    [ValidateSet('GUI','CLI','Both','Installer','All')] [string] $Targets = '',
    [switch] $UpdateSource,
    [switch] $NoInstall,
    [switch] $AssumeYes,
    [switch] $NoPause,
    [switch] $Compress
)

$script:CurrentBuildStep = 'Initial checks'
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:originalPath = $env:Path
$script:originalTls = [Net.ServicePointManager]::SecurityProtocol
$script:originalConsoleOutputEncoding = [Console]::OutputEncoding
$consoleEncodingChanged = $false
$PSNativeCommandUseErrorActionPreference = $false
$cacheLock = $null
$sourceLock = $null
$script:originalEnvironment = @{}
foreach ($name in @('CC','CGO_ENABLED','GOOS','GOARCH','GOAMD64','GOTOOLCHAIN','GOROOT','GOCACHE','GOMODCACHE','GOFLAGS','GOWORK','GOENV')) {
    $script:originalEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
$script:sourceURL = 'https://github.com/Picocrypt-NG/Picocrypt-NG.git'
$script:upstreamBranch = 'main'
$script:temporaryPaths = New-Object System.Collections.Generic.List[string]
$script:success = $false
$script:wasCancelled = $false

# Read a complete line so users can edit the choice before pressing Enter.
function Assert-WindowsFilePath([string] $FilePath, [switch] $Directory) {
    # Count UTF-16 code units before legacy APIs try to normalize the path.
    $parentLength = [Math]::Max($FilePath.LastIndexOf('/'),$FilePath.LastIndexOf('\'))
    if ($Directory) { $parentLength = $FilePath.TrimEnd([char[]]'\/').Length }
    if ($FilePath.Length -ge 260 -or $parentLength -ge 248) {
        throw "Windows path too long for legacy tools ($($FilePath.Length.ToString('N0')) characters, directory $($parentLength.ToString('N0'))). Use a shorter workspace. Path: $FilePath"
    }
}

# The short key names the file only. Callers must verify the complete published digest.
function Get-CompactCacheFile([string] $Directory, [string] $Digest, [string] $Suffix, [string] $Prefix = '') {
    if ($Digest -notmatch '^(?:[a-f0-9]{40}|[a-f0-9]{64}|[a-f0-9]{128})$') { throw 'Invalid cache digest.' }
    $short = [IO.Path]::Combine($Directory,($Prefix + $Digest.Substring(0,16) + $Suffix))
    $old = [IO.Path]::Combine($Directory,($Prefix + $Digest + $Suffix))
    if (-not [IO.File]::Exists($short) -and $old.Length -lt 260 -and [IO.File]::Exists($old)) { return $old }
    return $short
}

function New-StagingPath(
    [string] $Parent,
    [ValidatePattern('^\.[a-z]+(?:-[a-z]+)*-$|^\.f$')][string] $Prefix,
    [ValidateRange(8,12)][int] $TokenLength = 12
) {
    # Keep a short random suffix and reject collisions before creating anything.
    $token = [guid]::NewGuid().ToString('N').Substring(0,$TokenLength)
    $candidate = [IO.Path]::Combine($Parent,($Prefix + $token))
    Assert-WindowsFilePath $candidate -Directory
    if (Test-Path -LiteralPath $candidate) { throw "Staging path already exists: $candidate" }
    return $candidate
}

function New-DownloadStagingPath([string]$FinalPath) {
    # Keep the digest in the verified cache filename, not in the temporary name.
    # Windows curl can misreport long output paths as 'bad output glob' (exit 3).
    if ($FinalPath.Length -ge 260) { throw 'Download cache path is too long for legacy Windows tools. Use a shorter toolchain path; existing cache files are preserved.' }
    $directory = [IO.Path]::GetDirectoryName($FinalPath)
    if ([string]::IsNullOrWhiteSpace($directory)) { throw 'Expected an absolute download cache path.' }
    $temporary = [IO.Path]::Combine($directory,('.dl-' + [Guid]::NewGuid().ToString('N').Substring(0,12) + '.part'))
    if ($temporary.Length -ge 260) { throw 'Download staging path is too long. Use a shorter toolchain path.' }
    if ([IO.File]::Exists($temporary) -or [IO.Directory]::Exists($temporary)) { throw 'Download staging path already exists; preserved.' }
    $temporary
}

# Only pass private paths created by this run. Never descend into links or junctions.
function Remove-OwnedTree([string] $Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $pending = [Collections.Generic.Stack[string]]::new()
    $directories = [Collections.Generic.Stack[string]]::new()
    $pending.Push($Path)
    while ($pending.Count) {
        $current = $pending.Pop()
        $attributes = [IO.File]::GetAttributes($current)
        $directory = $attributes -band [IO.FileAttributes]::Directory
        if ($attributes -band [IO.FileAttributes]::ReparsePoint) {
            if ($directory) { [IO.Directory]::Delete($current,$false) }
            else { [IO.File]::Delete($current) }
            continue
        }
        if ($attributes -band [IO.FileAttributes]::ReadOnly) {
            [IO.File]::SetAttributes($current,($attributes -band (-bnot [IO.FileAttributes]::ReadOnly)))
        }
        if ($directory) {
            $directories.Push($current)
            foreach ($child in [IO.Directory]::EnumerateFileSystemEntries($current)) { $pending.Push($child) }
        } else { [IO.File]::Delete($current) }
    }
    while ($directories.Count) { [IO.Directory]::Delete($directories.Pop(),$false) }
}

function Clear-BuildTemporaryPath([string] $Path) {
    if (-not $Path) { return }
    try { Remove-OwnedTree $Path }
    catch { Write-Warning "Could not remove temporary path '$Path'. $($_.Exception.Message)" }
}

function Acquire-Lock([string] $Path) {
    if (Test-Path -LiteralPath $Path) { if ((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unsafe lock file: $Path" } }
    try { return [IO.File]::Open($Path,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None) }
    catch { throw "Could not acquire exclusive lock: $Path. Another build may be running. $($_.Exception.Message)" }
}

function Get-SourceLock([string] $Source, [string] $Project) {
    $directory = Join-Path $env:LOCALAPPDATA "$Project\locks"
    Assert-PortableDirectory $directory
    [void][IO.Directory]::CreateDirectory($directory)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Source.TrimEnd('\').ToUpperInvariant())
        $key = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')
    } finally { $sha.Dispose() }
    return Acquire-Lock (Join-Path $directory "$key.lock")
}

function Update-StandaloneCheckout([string] $Git, [string] $Directory, [string] $Branch) {
    if (Capture $Git @('-C',$Directory,'status','--porcelain','--untracked-files=normal')) {
        throw "Cannot update a checkout with local changes. Commit or move them first. Source: $Directory"
    }
    Step 'Updating the official checkout'
    Run $Git @('-C',$Directory,'fetch','--tags','origin',$Branch)
    Run $Git @('-C',$Directory,'merge-base','--is-ancestor','HEAD','FETCH_HEAD')
    Run $Git @('-C',$Directory,'merge','--ff-only','FETCH_HEAD')
    Run $Git @('-C',$Directory,'submodule','update','--init','--recursive')
}

function New-StandaloneCheckout([string] $Git, [string] $Destination, [string] $Url, [string] $Branch, [scriptblock] $Validate) {
    Step "Cloning official sources ($Branch)"
    $stage = New-StagingPath ([IO.Path]::GetDirectoryName($Destination)) '.clone-'
    New-Item -ItemType Directory -Path $stage -ErrorAction Stop | Out-Null
    try {
        Run $Git @('clone','--branch',$Branch,'--recurse-submodules','--',$Url,$stage)
        & $Validate $Git $stage
        [IO.Directory]::Move($stage,$Destination)
        $stage = ''
    } finally { Clear-BuildTemporaryPath $stage }
}

# Local publication time. Division slash (U+2215) and ratio sign (U+2236) are literal filename characters.
function Get-BuildOutputPath([string] $Root, [datetime] $Time = [datetime]::Now) {
    $label = $Time.ToString('yyyy∕MM∕dd HH∶mm∶ss', [Globalization.CultureInfo]::InvariantCulture)
    $path = Join-Path $Root $label
    $index = 1
    while (Test-Path -LiteralPath $path) {
        $index++
        $path = Join-Path $Root ('{0} ({1})' -f $label,$index)
    }
    return $path
}

function Write-BuildFailure([System.Management.Automation.ErrorRecord] $Failure) {
    Write-Host "`n[ERROR] [$script:CurrentBuildStep] $($Failure.Exception.Message)" -ForegroundColor Red
    if ($Failure.ScriptStackTrace) { Write-Host $Failure.ScriptStackTrace -ForegroundColor DarkGray }
}

function Wait-BuildExit([bool] $Skip) {
    if ($Skip -or [Console]::IsInputRedirected) { return }
    try { [void](Read-Host 'Press Enter to exit') }
    catch { Write-Verbose 'Interactive pause unavailable.' }
}

function Read-BuildSelection([string[]] $Options) {
    Write-Host "`nSelect build target:`n" -ForegroundColor Cyan
    for ($i = 0; $i -lt $Options.Count; $i++) {
        Write-Host ('  [{0}] {1}' -f ($i + 1),$Options[$i])
    }
    Write-Host "`n  [0] Exit`n"
    return (Read-MenuChoice "Select an option [0-$($Options.Count)]" ([string[]](0..$Options.Count)))
}

function Read-MenuChoice([string] $Prompt, [string[]] $Allowed) {
    while ($true) {
        $line = Read-Host $Prompt
        if ($null -eq $line) { throw 'Input ended before a choice was submitted.' }
        $choice = $line.Trim()
        Write-Host ''
        if ($choice -in $Allowed) {
            $script:MenuGapWritten = $true
            return $choice
        }
        Write-Host ("Enter one of the following options: {0}." -f ($Allowed -join ', ')) -ForegroundColor Yellow
    }
}

function Step([string] $Message) {
    $script:CurrentBuildStep = $Message
    # The prompt already printed the separator before the next stage.
    if (-not (Get-Variable -Name MenuGapWritten -Scope Script -ValueOnly -ErrorAction Ignore)) { Write-Host '' }
    $script:MenuGapWritten = $false
    Write-Host "=== $Message ===" -ForegroundColor Cyan
}

function Require-File([string] $Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Required file missing: $Path"
    }
}

function Run([string] $Exe, [string[]] $Arguments, [int[]] $Accepted = @(0)) {
    if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) { throw "Executable not found: $Exe" }
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $Exe @Arguments | Out-Host
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    if ($Accepted -notcontains $code) { throw "Command failed ($code): $Exe $($Arguments -join ' ')" }
}

function Invoke-Native([string] $Executable, [string[]] $Arguments, [string] $WorkingDirectory = '') {
    Require-File $Executable
    $pushed = $false
    try {
        if ($WorkingDirectory) { Push-Location -LiteralPath $WorkingDirectory; $pushed = $true }
        $previous = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            & $Executable @Arguments | Out-Host
            $code = $LASTEXITCODE
        } finally { $ErrorActionPreference = $previous }
        if ($code -ne 0) {
            throw "Command failed ($code): $Executable $($Arguments -join ' ')"
        }
    } finally {
        if ($pushed) { Pop-Location }
    }
}

function Capture([string] $Exe, [string[]] $Arguments, [int[]] $Accepted = @(0)) {
    if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) { throw "Executable not found: $Exe" }
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = @(& $Exe @Arguments 2>$null)
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    if ($Accepted -notcontains $code) { throw "Command failed ($code): $Exe $($Arguments -join ' ')" }
    return ($output -join "`n").Trim()
}

function Find-Exe([string] $Name) {
    $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $command) { return '' }
    return [string] $command.Source
}

function Refresh-Path {
    $items = @($env:Path, [Environment]::GetEnvironmentVariable('Path','Machine'), [Environment]::GetEnvironmentVariable('Path','User'))
    $env:Path = (($items -join ';') -split ';' | Where-Object { $_ } | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_) } | Select-Object -Unique) -join ';'
}

function Resolve-FullPath([string] $Path) {
    return [IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path))
}

function Get-ParentDirectory([string] $Path) {
    $fullPath = Resolve-FullPath $Path
    $rootPath = [IO.Path]::GetPathRoot($fullPath)
    if ($fullPath.TrimEnd('\', '/') -ieq $rootPath.TrimEnd('\', '/')) {
        return $rootPath
    }
    $parent = [IO.Path]::GetDirectoryName($fullPath.TrimEnd('\', '/'))
    if ([string]::IsNullOrWhiteSpace($parent)) { throw "Cannot determine parent directory: $fullPath" }
    return $parent
}

function Assert-SafeDirectory([string] $Path) {
    $current = Resolve-FullPath $Path
    while ($current) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force
            if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "Expected an ordinary directory (not a junction or symbolic link): $current"
            }
        }
        $parent = Get-ParentDirectory $current
        if ($parent -ieq $current) { break }
        $current = $parent
    }
}

function Ensure-Directory([string] $Path) {
    Assert-SafeDirectory $Path
    [void] [IO.Directory]::CreateDirectory((Resolve-FullPath $Path))
}

function Is-Within([string] $Child, [string] $Parent) {
    $childPath = [IO.Path]::GetFullPath($Child).TrimEnd('\', '/')
    $parentPath = [IO.Path]::GetFullPath($Parent).TrimEnd('\', '/')
    return ($childPath -ieq $parentPath -or
        $childPath.StartsWith($parentPath + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase))
}

function Validate-Source([string] $Directory) {
    foreach ($relative in @('VERSION','src/go.mod','src/go.sum','src/cmd/picocrypt','dist/windows/gui_resources.rc','dist/windows/versioninfo.rc','dist/windows/installer.nsi')) {
        if (-not (Test-Path -LiteralPath (Join-Path $Directory $relative))) {
            throw "Not a supported Picocrypt NG checkout; missing $relative in $Directory"
        }
    }
}

function Quote-NativeArgument([string]$Value) {
    # Windows CommandLineToArgvW/CRT-compatible quoting, including trailing backslashes.
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $b = [System.Text.StringBuilder]::new()
    [void]$b.Append('"'); $slashes = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq '\') { $slashes++; continue }
        if ($ch -eq '"') { [void]$b.Append(('\' * (2 * $slashes + 1))); [void]$b.Append('"') }
        else { [void]$b.Append(('\' * $slashes)); [void]$b.Append($ch) }
        $slashes = 0
    }
    [void]$b.Append(('\' * (2 * $slashes))); [void]$b.Append('"'); $b.ToString()
}
function Join-NativeArguments([string[]]$Arguments) { (($Arguments | ForEach-Object { Quote-NativeArgument $_ }) -join ' ') }
function Get-DownloadCurl {
    # Prefer the Windows-provided executable. Never resolve PowerShell's curl alias.
    $systemCurl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if ([IO.File]::Exists($systemCurl)) { return $systemCurl }
    # An elevated bootstrapper must not execute a user-controlled PATH binary.
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $principal = [Security.Principal.WindowsPrincipal]::new($identity)
        if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { return $null }
    } finally { $identity.Dispose() }
    $command = Get-Command -Name 'curl.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $command) { return $command.Source }
    return $null
}
function Invoke-CurlDownload([string]$Curl,[string]$Uri,[string]$Path,[switch]$SourceForge) {
    # Ignore .curlrc. Use the directory and leaf separately to avoid Windows output glob errors.
    $arguments = @('--disable','--globoff','--fail','--location','--proto','=https','--proto-redir','=https',
        '--connect-timeout','30','--speed-limit','1','--speed-time','120','--retry','2')
    if ($SourceForge) {
        $arguments += @('--max-time','300','--user-agent','Picocrypt-NG-Build-Bootstrapper','--write-out','HTTP %{http_code}; type: %{content_type}\n')
    }
    $arguments += @('--output',[IO.Path]::GetFileName($Path),'--url',$Uri)
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $Curl
    $info.WorkingDirectory = [IO.Path]::GetDirectoryName($Path)
    $info.Arguments = Join-NativeArguments $arguments
    $info.UseShellExecute = $false
    # Inherit stdout/stderr so the native meter is visible and never enters a PS pipeline.
    $process = [Diagnostics.Process]::new(); $process.StartInfo = $info
    $started = $false
    try {
        if (-not $process.Start()) { throw 'Unable to start curl.exe.' }
        $started = $true
        while (-not $process.WaitForExit(250)) { }
        if ($process.ExitCode -ne 0) { throw "curl.exe download failed (exit $($process.ExitCode))." }
        if ($SourceForge) { Write-Host ('Downloaded {0:N0} bytes.' -f [IO.FileInfo]::new($Path).Length) }
    } finally {
        # Cancel only this operation's own process, never other curl sessions.
        if ($started -and -not $process.HasExited) {
            try { $process.Kill(); $process.WaitForExit() } catch { if (-not $process.HasExited) { throw } }
        }
        $process.Dispose()
    }
}
function Invoke-BitsDownload([string]$Uri,[string]$Path) {
    $job = $null
    try {
        Import-Module BitsTransfer -ErrorAction Stop
        $job = Start-BitsTransfer -Source $Uri -Destination $Path -Priority Foreground -Asynchronous -DisplayName ('Bootstrapper-download-'+[Guid]::NewGuid().ToString('N')) -ErrorAction Stop
        $lastBytes = [uint64]0; $idle = [Diagnostics.Stopwatch]::StartNew()
        do {
            try { $state = Get-BitsTransfer -JobId $job.JobId -ErrorAction Stop }
            catch {
                if ($_.CategoryInfo.Category -eq 'ObjectNotFound') { throw [OperationCanceledException]::new('BITS job no longer exists.') }
                throw
            }
            if ($null -eq $state) { throw [OperationCanceledException]::new('BITS job no longer exists.') }
            $job = $state
            switch ([string]$job.JobState) {
                'Transferred' { Complete-BitsTransfer -BitsJob $job -ErrorAction Stop | Out-Null; $job = $null; return }
                'Error' { throw "BITS transfer failed: $($job.ErrorDescription)" }
                'TransientError' { throw "BITS transient transfer error: $($job.ErrorDescription)" }
                { $_ -in @('Cancelled','Canceled') } { throw [OperationCanceledException]::new('BITS transfer was cancelled.') }
                'Suspended' { throw [OperationCanceledException]::new('BITS transfer was suspended.') }
                'Acknowledged' { throw 'BITS transfer ended unexpectedly.' }
            }
            $received = [uint64]$job.BytesTransferred
            if ($received -ne $lastBytes) { $lastBytes = $received; $idle.Restart() }
            if ($idle.Elapsed.TotalSeconds -ge 120) { throw 'BITS transfer made no progress for 120 seconds.' }
            if ($job.BytesTotal -gt 0 -and $job.BytesTotal -ne [uint64]::MaxValue) {
                Write-Host ('  BITS: {0:N1} / {1:N1} MiB ({2:N1}%)' -f ($received/1MB),($job.BytesTotal/1MB),(100.0*$received/$job.BytesTotal))
            } else { Write-Host ('  BITS: {0:N1} MiB received' -f ($received/1MB)) }
            Start-Sleep -Seconds 5
        } while ($true)
    } finally {
        if ($null -ne $job) { Remove-BitsTransfer -BitsJob $job -Confirm:$false -ErrorAction SilentlyContinue }
    }
}
# Public HTTPS files only. The caller owns staging, verification, promotion and cleanup.
function Receive-DownloadFile([string]$Uri,[string]$Path,[int]$TimeoutSec=900,[switch]$SourceForge) {
    if (-not [IO.Path]::IsPathRooted($Path) -or $Path.Length -ge 260) { throw 'Use a shorter, absolute download path.' }
    if (-not ([uri]$Uri).IsAbsoluteUri -or ([uri]$Uri).Scheme -ne 'https') { throw 'Only HTTPS downloads are supported.' }
    if (Test-Path -LiteralPath $Path) { throw 'Download destination already exists; refusing to overwrite it.' }
    $curl = Get-DownloadCurl
    if ($curl) {
        Write-Host 'Download transport: curl.exe'
        try { Invoke-CurlDownload $curl $Uri $Path -SourceForge:$SourceForge }
        catch {
            if ($_.Exception.Message -notmatch '^curl\.exe download failed \(exit (5|6|7|16|18|22|28|52|55|56|92)\)\.$') { throw }
            Write-Warning "$($_.Exception.Message) Trying another HTTPS transport."
            if ([IO.File]::Exists($Path)) { [IO.File]::Delete($Path) }
            $curl = $null
        }
    }
    if (-not $curl) {
        $completed = $false
        if (Get-Command -Name Start-BitsTransfer -ErrorAction SilentlyContinue) {
            Write-Host 'Download transport: BITS (foreground)'
            try { Invoke-BitsDownload $Uri $Path; $completed = $true }
            catch {
                if ($_.Exception -is [System.Management.Automation.PipelineStoppedException] -or $_.Exception -is [OperationCanceledException]) { throw }
                Write-Warning "BITS failed: $($_.Exception.Message). Falling back to Invoke-WebRequest."
                if ([IO.File]::Exists($Path)) { [IO.File]::Delete($Path) }
            }
        }
        if (-not $completed) {
            Write-Host 'Download transport: Invoke-WebRequest (console progress disabled)'
            # Local preference only: avoid the Windows PowerShell 5.1 rendering bottleneck.
            $ProgressPreference = 'SilentlyContinue'
            $options = @{}
            if ($SourceForge) { $options.UserAgent = 'Picocrypt-NG-Build-Bootstrapper'; $options.MaximumRedirection = 0 }
            Invoke-WebRequest @options -UseBasicParsing -Uri $Uri -TimeoutSec $TimeoutSec -OutFile $Path -ErrorAction Stop
        }
    }
    if (-not [IO.File]::Exists($Path) -or (Get-Item -LiteralPath $Path -Force).Length -le 0) { throw 'Download did not produce a nonempty file.' }
}

function Assert-PortableDirectory([string] $Directory) {
    $item = [IO.DirectoryInfo]::new($Directory)
    while ($null -ne $item) {
        if ((Test-Path -LiteralPath $item.FullName) -and
            (-not $item.Exists -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
            throw "Unsafe tool directory: $($item.FullName)"
        }
        $item = $item.Parent
    }
}

function Test-PortableTool([string] $Exe, [string] $VersionPattern) {
    if (-not [IO.File]::Exists($Exe)) { return $false }
    Assert-PortableDirectory ([IO.Path]::GetDirectoryName($Exe))
    if ([IO.File]::GetAttributes($Exe) -band [IO.FileAttributes]::ReparsePoint) { throw "Linked executable: $Exe" }
    return ((Capture $Exe @('--version')) -match $VersionPattern)
}

function Refresh-FallbackPath {
    $entries = @($env:Path -split ';') + @([Environment]::GetEnvironmentVariable('Path','Machine') -split ';') + @([Environment]::GetEnvironmentVariable('Path','User') -split ';')
    $env:Path = (($entries | Where-Object { $_ } | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_) } | Select-Object -Unique) -join ';')
}

# A command alias may exist without a working App Installer registration.
# Probe the actual executable and also check the standard per-user alias path
# when the current console inherited an old PATH.
function Find-WorkingWinGet {
    $candidates = @(Get-Command 'winget.exe' -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
    $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    if ($localAppData) {
        $aliasPath = Join-Path $localAppData 'Microsoft\WindowsApps\winget.exe'
        if (Test-Path -LiteralPath $aliasPath -PathType Leaf) { $candidates += $aliasPath }
    }
    foreach ($candidate in ($candidates | Where-Object { $_ } | Select-Object -Unique)) {
        try { $version = & $candidate --version 2>$null; if ($LASTEXITCODE -ne 0) { continue } } catch { continue }
        if ($version -match '(?m)^v?\d+\.\d+') { return $candidate }
    }
    return $null
}

# Register an existing/provisioned App Installer without downloading an update.
# This is a recovery probe, not a mandatory prerequisite: a clean Windows image
# may have no package to register yet.
function Register-ExistingAppInstaller {
    $command = Get-Command 'Add-AppxPackage' -ErrorAction SilentlyContinue
    if ($null -eq $command -or -not $command.Parameters.ContainsKey('RegisterByFamilyName')) { return }
    try {
        Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop | Out-Null
    } catch {
        Write-Warning "App Installer registration did not succeed: $($_.Exception.Message)"
    }
}

function Install-WinGetClient {
    if ($NoInstall) { throw 'WinGet setup disabled by -NoInstall.' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if ([Environment]::OSVersion.Version.Build -lt 17763) {
        throw 'WinGet requires Windows 10 version 1809 (build 17763) or a newer supported Windows release.'
    }
    Step 'Bootstrapping WinGet using Microsoft.WinGet.Client'
    try {
        $module = Get-Module -ListAvailable -Name 'Microsoft.WinGet.Client' | Sort-Object Version -Descending | Select-Object -First 1
        if ($null -eq $module) {
            # Older Windows PowerShell installations may lack the NuGet provider.
            # TLS 1.2 has already been enabled by the main script.
            $provider = Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' } | Select-Object -First 1
            if ($null -eq $provider) {
                Write-Host 'Installing NuGet package provider (current user)...'
                Install-PackageProvider -Name NuGet -MinimumVersion '2.8.5.201' -Scope CurrentUser -Force -ErrorAction Stop | Out-Null
            }
            $gallery = Get-PSRepository -Name PSGallery -ErrorAction Stop
            if ($gallery.SourceLocation.TrimEnd('/') -notin @('https://www.powershellgallery.com/api/v2','https://powershellgallery.com/api/v2')) {
                throw "PSGallery does not point to the official PowerShell Gallery: $($gallery.SourceLocation)"
            }
            Write-Host 'Installing Microsoft.WinGet.Client from PSGallery (current user)...'
            Install-Module -Name Microsoft.WinGet.Client -Repository PSGallery -Scope CurrentUser -Force -Confirm:$false -ErrorAction Stop
            $module = Get-Module -ListAvailable -Name 'Microsoft.WinGet.Client' | Sort-Object Version -Descending | Select-Object -First 1
        }
        if ($null -eq $module) { throw 'Microsoft.WinGet.Client could not be located after installation.' }
        Import-Module -Name $module.Path -ErrorAction Stop
        $repair = Get-Command 'Microsoft.WinGet.Client\Repair-WinGetPackageManager' -ErrorAction Stop
        if (-not $repair.Parameters.ContainsKey('Latest')) { throw 'The installed Microsoft.WinGet.Client module does not support -Latest. Update the module before retrying.' }
        Write-Host 'Installing or repairing the stable WinGet client for the current user...'
        # Do not use -Force: it can terminate a running WinGet client.
        & $repair -Latest -ErrorAction Stop | Out-Host
    } catch {
        throw "WinGet bootstrap failed: $($_.Exception.Message). AppX deployment, PowerShell Gallery and GitHub release downloads must be available. See https://learn.microsoft.com/windows/package-manager/winget/ for supported setup methods."
    }
}

function Ensure-WinGet {
    $ProgressPreference = 'SilentlyContinue'
    Refresh-FallbackPath
    $winget = Find-WorkingWinGet
    if ($winget) { return $winget }
    if ($NoInstall) { throw 'WinGet is unavailable; installation disabled by -NoInstall.' }

    Step 'Checking App Installer registration'
    Register-ExistingAppInstaller
    Refresh-FallbackPath
    $winget = Find-WorkingWinGet
    if ($winget) { return $winget }

    Install-WinGetClient

    Refresh-FallbackPath
    $winget = Find-WorkingWinGet
    if (-not $winget) {
        Register-ExistingAppInstaller
        Refresh-FallbackPath
        $winget = Find-WorkingWinGet
    }
    if (-not $winget) {
        throw 'WinGet bootstrap completed but winget.exe is still unavailable or cannot run. Check the App Installer execution alias, AppX deployment logs and applicable Windows policies, then rerun the script.'
    }
    Write-Host "WinGet available: $winget" -ForegroundColor Green
    return $winget
}

function Install-FallbackPackage([string] $Id, [string] $Version = '', [switch] $AutoArchitecture) {
    if ($NoInstall) { throw "Missing prerequisite: $Id. Installation disabled by -NoInstall." }
    $winget = Ensure-WinGet
    Step "Installing $Id"
    $arguments = @('install','--id',$Id,'--exact','--source','winget','--silent','--disable-interactivity','--accept-package-agreements','--accept-source-agreements')
    if (-not $AutoArchitecture) { $arguments += @('--architecture','x64') }
    if ($Version) { $arguments += @('--version',$Version) }
    # Never force an upgrade or downgrade of a developer's existing tools.
    $arguments += '--no-upgrade'
    # PACKAGE_ALREADY_INSTALLED is acceptable only if the subsequent tool check succeeds.
    # WinGet emits UTF-8 and redraws its progress in the native console.
    # Do not route its stdout through the PowerShell object pipeline.
    $previousEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        Write-Host "> $winget $($arguments -join ' ')" -ForegroundColor DarkGray
        # The arguments above are whitespace-free switches, package IDs and versions.
        $process = Start-Process -FilePath $winget -ArgumentList $arguments -NoNewWindow -Wait -PassThru
        $code = $process.ExitCode
        if (@(0,-1978335135) -notcontains $code) {
            throw "$winget failed with exit code $code (0x$('{0:X8}' -f $code))."
        }
    } finally {
        [Console]::OutputEncoding = $previousEncoding
    }
    Refresh-FallbackPath
}

function Test-ToolUnavailable([Exception] $Failure) {
    # Only availability failures may switch providers or start an installer.
    while ($null -ne $Failure) {
        if ($Failure -is [OperationCanceledException] -or $Failure -is [System.Management.Automation.PipelineStoppedException]) { return $false }
        if ($Failure -is [Net.WebException]) {
            return ($Failure.Status.ToString() -in @('NameResolutionFailure','ProxyNameResolutionFailure','ConnectFailure','ConnectionClosed','ProtocolError','Timeout','ReceiveFailure','SendFailure','KeepAliveFailure'))
        }
        if ($Failure -is [TimeoutException] -or $Failure -is [Net.Sockets.SocketException] -or
            $Failure.GetType().Name -eq 'HttpResponseException' -or $Failure.Data['MissingReleaseAsset']) { return $true }
        $Failure = $Failure.InnerException
    }
    return $false
}

function Stop-MissingAsset([string] $Name) {
    $failure = [InvalidOperationException]::new("No compatible portable release for $Name.")
    $failure.Data['MissingReleaseAsset'] = $true
    throw $failure
}

function Get-PortableTool([string] $Root, [string] $Name, [string] $Repository,
                          [string] $AssetPattern, [string] $RelativeExe, [string] $VersionPattern) {
    $destination = Join-Path $Root $Name
    $exe = Join-Path $destination $RelativeExe
    Assert-PortableDirectory $destination
    if (Test-Path -LiteralPath $destination) {
        if (Test-PortableTool $exe $VersionPattern) { return $exe }
        throw "Incomplete $Name cache. Inspect or move it aside: $destination"
    }
    if ($NoInstall) { throw "$Name unavailable (-NoInstall)." }
    Step "Resolving portable $Name for Windows x64"
    $ProgressPreference = 'SilentlyContinue'
    try { $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repository/releases/latest" -UseBasicParsing -TimeoutSec 60 -Headers @{ 'User-Agent' = 'Windows-Build-Bootstrapper' } }
    catch {
        if ($Name -ne 'MinGit' -or -not (Test-ToolUnavailable $_.Exception)) { throw }
        Write-Warning 'GitHub release API unavailable. Checking MinGit metadata from Scoop Main.'
        $manifest = Invoke-RestMethod -Uri 'https://raw.githubusercontent.com/ScoopInstaller/Main/master/bucket/mingit.json' -UseBasicParsing -TimeoutSec 60
        $entry = $manifest.architecture.'64bit'
        if ($entry.url -cnotmatch '^https://github\.com/git-for-windows/git/releases/download/(v[0-9.]+windows\.[0-9]+)/(MinGit-[0-9.]+-64-bit\.zip)$') { throw 'Unexpected MinGit manifest URL.' }
        $release = [pscustomobject]@{tag_name=$Matches[1];draft=$false;prerelease=$false;assets=@(
            [pscustomobject]@{name=$Matches[2];browser_download_url=$entry.url;digest="sha256:$($entry.hash)"}
        )}
    }
    $assets = @($release.assets | Where-Object { $_.name -cmatch $AssetPattern })
    if (-not $release.draft -and -not $release.prerelease -and $assets.Count -eq 0) { Stop-MissingAsset $Name }
    if ($release.draft -or $release.prerelease -or $assets.Count -ne 1) { throw "Expected one stable $Name x64 ZIP." }
    $asset = $assets[0]
    $tag = $release.tag_name
    $url = "https://github.com/$Repository/releases/download/$tag/$($asset.name)"
    if ($tag -cnotmatch '^v?[0-9][0-9A-Za-z.-]*$' -or $asset.browser_download_url -cne $url -or
        -not $asset.PSObject.Properties['digest'] -or $asset.digest -notmatch '^sha256:([a-f0-9]{64})$') {
        throw "Missing or invalid official $Name release URL or SHA-256."
    }
    $hash = $Matches[1]
    $downloads = Join-Path $Root 'downloads'
    Assert-PortableDirectory $downloads
    $archive = Get-CompactCacheFile $downloads $hash '.zip' "$Name-"
    Assert-WindowsFilePath $archive
    [void][IO.Directory]::CreateDirectory($downloads)
    if (-not (Test-Path -LiteralPath $archive)) {
        $partial = New-DownloadStagingPath $archive
        try {
            Write-Host "Downloading: $url"
            Receive-DownloadFile -Uri $url -Path $partial
            if ((Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash -ine $hash) { throw "$Name SHA-256 mismatch." }
            [IO.File]::Move($partial,$archive)
        } finally {
            if ([IO.File]::Exists($partial)) { [IO.File]::Delete($partial) }
        }
    } elseif (([IO.File]::GetAttributes($archive) -band [IO.FileAttributes]::ReparsePoint) -or
              (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ine $hash) {
        throw "Unsafe or corrupt cached ZIP: $archive"
    }
    $stage = New-StagingPath $Root '.kit-'
    try {
        Expand-ToolZip $archive $stage -FinalRoot $destination
        if (-not (Test-PortableTool (Join-Path $stage $RelativeExe) $VersionPattern)) { throw "Invalid portable $Name executable." }
        [IO.Directory]::Move($stage,$destination)
    } finally {
        Clear-BuildTemporaryPath $stage
    }
    if (-not (Test-PortableTool $exe $VersionPattern)) { throw "$Name failed validation at $exe" }
    return $exe
}

function Find-Git {
    $candidates = @(Get-Command 'git.exe' -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
    foreach ($root in @($env:ProgramFiles,$env:LOCALAPPDATA)) {
        if ($root) { $candidates += Join-Path $root 'Git/cmd/git.exe'; $candidates += Join-Path $root 'Programs/Git/cmd/git.exe' }
    }
    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if ([IO.File]::Exists($candidate)) {
            try { if ((Capture $candidate @('--version')) -match '^git version \d+\.') { return $candidate } }
            catch { Write-Verbose $_.Exception.Message }
        }
    }
    return ''
}

function Ensure-Git([string] $Root) {
    $exe = Find-Git
    if (-not $exe) {
        try { $exe = Get-PortableTool $Root 'MinGit' 'git-for-windows/git' '^MinGit-[0-9]+(?:\.[0-9]+)+-64-bit\.zip$' 'cmd/git.exe' '^git version \d+\.' }
        catch {
            if ($NoInstall -or -not (Test-ToolUnavailable $_.Exception)) { throw }
            Write-Warning $_.Exception.Message
            Install-FallbackPackage 'Git.Git'
            $exe = Find-Git
            if (-not $exe) { throw 'Git unavailable after WinGet installation.' }
        }
    }
    # Expose Git to subprocesses only. The outer finally restores PATH.
    $env:Path = [IO.Path]::GetDirectoryName($exe) + [IO.Path]::PathSeparator + $env:Path
    Write-Host "Git: $exe"
    return $exe
}

function Assert-SafeStandalone([string] $Git, [string] $Directory) {
    Validate-Source $Directory
    $top = Capture $Git @('-C',$Directory,'rev-parse','--show-toplevel')
    if ((Resolve-FullPath $top) -ine (Resolve-FullPath $Directory)) { throw "Not a Git repository root: $Directory" }
    $origin = Capture $Git @('-C',$Directory,'remote','get-url','origin')
    if ($origin -notmatch '^(?i:https://github\.com/Picocrypt-NG/Picocrypt-NG(?:\.git)?|git@github\.com:Picocrypt-NG/Picocrypt-NG\.git)$') {
        throw "Unexpected standalone clone origin: $origin"
    }
    $branch = Capture $Git @('-C',$Directory,'symbolic-ref','--short','HEAD')
    if ($branch -cne $script:upstreamBranch) { throw "Refusing to update checkout on branch $branch; expected main." }
}

function Ensure-Source([string] $Directory, [bool] $Standalone, [bool] $Update) {
    if (-not $Standalone) {
        if ($Update) { throw '-UpdateSource is only valid for a standalone checkout.' }
        Validate-Source $Directory
        return
    }
    $git = Ensure-Git $script:cacheRoot
    if (-not (Test-Path -LiteralPath $Directory)) {
        $parent = Get-ParentDirectory $Directory
        Ensure-Directory $parent
        New-StandaloneCheckout $git $Directory $script:sourceURL $script:upstreamBranch { param($g,$checkout) Assert-SafeStandalone $g $checkout }
        return
    }
    Assert-SafeStandalone $git $Directory
    if ($Update) {
        Update-StandaloneCheckout $git $Directory $script:upstreamBranch
        Assert-SafeStandalone $git $Directory
    } else { Write-Host "Reusing checkout: $Directory" }
}

function Download-Verified([string] $URL, [string] $Archive, [string] $ExpectedSHA256) {
    if ($ExpectedSHA256 -notmatch '^[a-fA-F0-9]{64}$') { throw "Invalid expected SHA-256 for $Archive" }
    Ensure-Directory (Get-ParentDirectory $Archive)
    if (Test-Path -LiteralPath $Archive -PathType Leaf) {
        if ((Get-Item -LiteralPath $Archive -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Refusing linked cached archive: $Archive" }
        $digest = (Get-FileHash -LiteralPath $Archive -Algorithm SHA256).Hash
        if ($digest -ieq $ExpectedSHA256) { return }
        throw "Cached archive hash mismatch; remove manually after inspection: $Archive"
    }
    if ($NoInstall) { throw "Required download missing and -NoInstall specified: $Archive" }
    $partial = New-DownloadStagingPath $Archive
    $script:temporaryPaths.Add($partial)
    try {
        Write-Host "Downloading: $URL"
        Receive-DownloadFile -Uri $URL -Path $partial
        $actual = (Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash
        if ($actual -ine $ExpectedSHA256) { throw "Checksum mismatch for $URL (expected $ExpectedSHA256, actual $actual)" }
        [IO.File]::Move($partial, $Archive)
    } finally {
        if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Force }
    }
}

# The caller has verified SHA-256 and owns the staging path. Validate every
# entry before either extractor runs. Keep the input read-locked across retries.
function Expand-ToolZip([string] $Archive, [string] $Stage, [string] $FinalRoot = '') {
    $ProgressPreference = 'Continue'
    $activity = 'Extracting ' + [IO.Path]::GetFileName($Archive)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
    $stream = [IO.File]::OpenRead($Archive)
    $zip = $null
    try {
        $zip = [IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Read,$true)
        $total = $zip.Entries.Count
        if (-not $total) { throw "Empty ZIP: $Archive" }
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $paths = [Collections.Generic.List[string]]::new($total)
        $separator = [IO.Path]::DirectorySeparatorChar
        $prefix = [IO.Path]::GetFullPath($Stage) + $separator
        $longestPrefix = $prefix
        if ($FinalRoot) {
            $published = [IO.Path]::GetFullPath($FinalRoot) + $separator
            if ($published.Length -gt $prefix.Length) { $longestPrefix = $published }
        }
        $attributesAvailable = $null -ne $zip.Entries[0].PSObject.Properties['ExternalAttributes']
        Write-Progress -Id 31 -Activity $activity -Status ('Checking {0:N0} entries' -f $total) -PercentComplete 0
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName.Replace('\','/')
            $directory = $name.EndsWith('/')
            if ($name -match '(^/|//|[\x00-\x1f:<>|?*"]|[ .](/|$)|(^|/)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|/|$))' -or
                -not $name -or ($directory -and $entry.Length) -or
                ($attributesAvailable -and (($entry.ExternalAttributes -band 0x400) -or
                    (($entry.ExternalAttributes -shr 16) -band 0xF000) -eq 0xA000))) {
                throw "Unsafe ZIP entry: $name"
            }
            # Check the deeper tree before writing anything or trying either extractor.
            if ($longestPrefix.Length + $name.Length -ge 248) {
                Assert-WindowsFilePath ($longestPrefix + $name) -Directory:$directory
            }
            $path = [IO.Path]::GetFullPath($prefix + $name.Replace([char]'/',$separator))
            if (-not $path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or
                -not $seen.Add($path.TrimEnd($separator))) { throw "Unsafe or duplicate ZIP entry: $name" }
            $paths.Add($path)
        }
        New-Item -ItemType Directory -Path $Stage -ErrorAction Stop | Out-Null
        try {
            Expand-ZipEntries $zip $paths $activity
        } catch {
            $cause = $_.Exception.GetBaseException()
            if ($cause -is [OperationCanceledException] -or $cause -is [Management.Automation.PipelineStoppedException] -or
                $cause -is [IO.InvalidDataException] -or $cause -is [UnauthorizedAccessException] -or
                $cause -is [Security.SecurityException] -or $cause -is [IO.PathTooLongException] -or
                ($cause.HResult -band 65535) -in @(39,112)) { throw }
            Write-Warning ".NET extraction failed: $($cause.Message). Retrying with Expand-Archive."
            [IO.Directory]::Delete($Stage,$true)
            New-Item -ItemType Directory -Path $Stage -ErrorAction Stop | Out-Null
            Write-Progress -Id 31 -Activity $activity -Status 'Retrying with Expand-Archive' -PercentComplete -1
            & {
                $ProgressPreference = 'SilentlyContinue'
                Expand-Archive -LiteralPath $Archive -DestinationPath $Stage -ErrorAction Stop
            }
            # Older module versions can skip entries. Check the complete retry.
            for ($i = 0; $i -lt $total; $i++) {
                $path = $paths[$i]
                if ($path.EndsWith([string]$separator)) {
                    [void][IO.Directory]::CreateDirectory($path)
                } elseif (-not [IO.File]::Exists($path) -or [IO.FileInfo]::new($path).Length -ne $zip.Entries[$i].Length) {
                    throw "Incomplete Expand-Archive output: $path"
                }
            }
        }
        Write-Host ('Extracted {0:N0} entries in {1:N1} s.' -f $total,$clock.Elapsed.TotalSeconds)
    } finally {
        if ($null -ne $zip) { $zip.Dispose() }
        $stream.Dispose()
        Write-Progress -Id 31 -Activity $activity -Completed
    }
}

function Expand-ZipEntries($Zip, $Paths, [string] $Activity) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    $total = $Zip.Entries.Count
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $parents = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $done = 0
    foreach ($entry in $Zip.Entries) {
        $path = $Paths[$done]
        if ($path.EndsWith([string][IO.Path]::DirectorySeparatorChar)) {
            [void][IO.Directory]::CreateDirectory($path)
        } else {
            $parent = [IO.Path]::GetDirectoryName($path)
            if ($parents.Add($parent)) { [void][IO.Directory]::CreateDirectory($parent) }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$path,$false)
        }
        $done++
        if ($timer.ElapsedMilliseconds -ge 500 -or $done -eq $total) {
            $percent = [Math]::Floor(100.0 * $done / $total)
            Write-Progress -Id 31 -Activity $Activity -Status ('{0}% ({1:N0} / {2:N0} entries)' -f $percent,$done,$total) -PercentComplete $percent
            $timer.Restart()
        }
    }
}

function Extract-VerifiedZip([string] $Archive, [string] $Destination, [string] $ProbeRelative) {
    Assert-SafeDirectory $Destination
    if (Test-Path -LiteralPath $Destination) {
        Require-File (Join-Path $Destination $ProbeRelative)
        return
    }
    $stage = New-StagingPath ([IO.Path]::GetDirectoryName($Destination)) '.kit-'
    $script:temporaryPaths.Add($stage)
    Expand-ToolZip $Archive $stage -FinalRoot $Destination
    Require-File (Join-Path $stage $ProbeRelative)
    [IO.Directory]::Move($stage, $Destination)
}

function Get-RequiredGoVersion([string] $Root) {
    $modulePath = Join-Path $Root 'src\go.mod'
    $actionPath = Join-Path $Root '.github\actions\build-windows\action.yml'
    $content = [IO.File]::ReadAllText($modulePath)
    $minimum = Read-UniqueValue $content '(?m)^go[ \t]+(\d+\.\d+(?:\.\d+)?)[ \t]*\r?$' 'Go module minimum version'
    $action = [IO.File]::ReadAllText($actionPath)
    $pin = Read-UniqueValue $action '(?m)^\s*go-version[ \t]*:[ \t]*["'']?(\d+\.\d+\.\d+)["'']?[ \t]*(?:#[^\r\n]*)?\r?$' 'Windows build Go version'
    $minimumVersion = if ($minimum -match '^\d+\.\d+$') { [version]"$minimum.0" } else { [version]$minimum }
    if ([version]$pin -lt $minimumVersion) { throw "Windows build Go version $pin is below the go.mod minimum $minimum." }
    $toolchain = [regex]::Matches($content, '(?m)^toolchain[ \t]+([^\r\n]+)')
    if ($toolchain.Count -gt 1) { throw 'Ambiguous go.mod toolchain directive.' }
    if ($toolchain.Count -eq 1) {
        $value = $toolchain[0].Groups[1].Value.Trim()
        if ($value -ne 'default') {
            $toolchainVersion = [regex]::Match($value, '^go(\d+\.\d+\.\d+)$')
            if (-not $toolchainVersion.Success) { throw "Unsupported go.mod toolchain directive: $value" }
            if ([version]$pin -lt [version]($toolchainVersion.Groups[1].Value)) { throw "Windows build Go version $pin is below the requested toolchain $value." }
        }
    }
    return $pin
}

function Find-GoVersion([string] $Version, [string[]] $Candidates) {
    foreach ($exe in ($Candidates | Where-Object { $_ } | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { continue }
        try {
            if ((Capture $exe @('version')) -match "^go version go$([regex]::Escape($Version)) windows/amd64$") { return $exe }
        } catch { Write-Verbose $_.Exception.Message }
    }
    return ''
}

function Get-GoArchiveSHA256([string] $Version, [string] $Filename) {
    $ProgressPreference = 'SilentlyContinue'
    Step 'Reading official Go release checksums'
    $releases = @(Invoke-RestMethod -Uri 'https://go.dev/dl/?mode=json&include=all' -TimeoutSec 120 -UseBasicParsing)
    $matches = @($releases | Where-Object { $_.version -ceq "go$Version" })
    if ($matches.Count -ne 1) { throw "Go $Version not found unambiguously in the official Go release index." }
    $files = @($matches[0].files | Where-Object { $_.filename -ceq $Filename -and $_.os -ceq 'windows' -and $_.arch -ceq 'amd64' -and $_.kind -ceq 'archive' })
    if ($files.Count -ne 1 -or $files[0].sha256 -notmatch '^[a-fA-F0-9]{64}$') {
        throw "Official Go release metadata lacks the expected Windows x64 archive: $Filename"
    }
    return [string] $files[0].sha256
}

function Ensure-Go([string] $Version, [string] $CacheRoot) {
    Refresh-Path
    $cached = Join-Path $CacheRoot "Go-$Version\go\bin\go.exe"
    $candidates = @(Get-Command 'go.exe' -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
    $candidates += @((Join-Path $env:ProgramFiles 'Go\bin\go.exe'), $cached)
    $exe = Find-GoVersion $Version $candidates
    if ($exe) { return $exe }
    if ($NoInstall) { throw "Go $Version is required; no compatible installation found (-NoInstall)." }
    $filename = "go$Version.windows-amd64.zip"
    $digest = Get-GoArchiveSHA256 $Version $filename
    $zip = Join-Path $CacheRoot ("downloads\" + $filename)
    Download-Verified "https://go.dev/dl/$filename" $zip $digest
    Step "Extracting Go $Version"
    Extract-VerifiedZip $zip (Join-Path $CacheRoot "Go-$Version") 'go\bin\go.exe'
    $exe = Find-GoVersion $Version @($cached)
    if (-not $exe) { throw "Go $Version could not be validated after extraction." }
    return $exe
}

function Test-Mingw([string] $Directory, [string] $GccVersion, [string] $BinutilsVersion) {
    $gcc = Join-Path $Directory 'gcc.exe'
    $windres = Join-Path $Directory 'windres.exe'
    if (-not (Test-Path -LiteralPath $gcc -PathType Leaf) -or -not (Test-Path -LiteralPath $windres -PathType Leaf)) { return $false }
    $oldPath = $env:Path
    try {
        $env:Path = $Directory + ';' + $oldPath
        $actualGcc = Capture $gcc @('-dumpfullversion')
        $target = Capture $gcc @('-dumpmachine')
        $banner = Capture $windres @('--version')
        $firstLine = ($banner -split '\r?\n')[0]
        Write-Host "  Compiler: $Directory"
        Write-Host "  GCC: $actualGcc; target: $target"
        Write-Host "  windres: $firstLine"
        if ($actualGcc -cne $GccVersion -or $target -notmatch '^x86_64-.*mingw32$') {
            Write-Host "  Rejected: expected GCC $GccVersion targeting Windows x64." -ForegroundColor Yellow
            return $false
        }
        # GNU and WinLibs use different vendor descriptions in the banner.
        $versionMatch = [regex]::Match($firstLine, '^GNU windres\s+\([^\r\n]+\)\s+([0-9]+\.[0-9]+(?:\.[0-9]+)*)\s*$')
        if (-not $versionMatch.Success) {
            Write-Host '  Rejected: unrecognized windres version banner.' -ForegroundColor Yellow
            return $false
        }
        $actualBinutils = $versionMatch.Groups[1].Value
        if ($actualBinutils -cne $BinutilsVersion) {
            Write-Host "  Rejected: expected Binutils $BinutilsVersion; detected $actualBinutils." -ForegroundColor Yellow
            return $false
        }
        Write-Host '  Compiler versions match.' -ForegroundColor Green
        return $true
    } catch {
        Write-Host "  Compiler probe failed: $($_.Exception.Message)" -ForegroundColor Yellow
        return $false
    } finally { $env:Path = $oldPath }
}

function Read-ResourceRequirements([string] $Root) {
    $path = Join-Path $Root '.github\scripts\build-windows-gui.ps1'
    Require-File $path
    $content = [IO.File]::ReadAllText($path)
    # Upstream stores the detected version in $gccVersion and compares it to a literal.
    $gcc = [regex]::Matches($content, '\$gccVersion\s+-c?ne\s+''([0-9.]+)''')
    $binutils = [regex]::Matches($content, '\$binutilsVersion\s*=\s*''([0-9.]+)''')
    if ($gcc.Count -ne 1 -or $binutils.Count -ne 1) { throw "Cannot resolve compiler requirements from $path (GCC matches: $($gcc.Count); Binutils matches: $($binutils.Count))." }
    return @{ GCC = $gcc[0].Groups[1].Value; Binutils = $binutils[0].Groups[1].Value }
}

function Test-MingwBuild([string] $Directory, [string] $Go, [string] $SourceDir, [string] $CacheRoot) {
    # Version checks do not exercise nested CRT / Windows headers or GCC's internal paths.
    $probe = New-StagingPath $CacheRoot '.probe-'
    $savedPath = $env:PATH
    $savedCC = $env:CC
    [void](New-Item -ItemType Directory -Path $probe -ErrorAction Stop)
    try {
        Set-BuildCompiler $Directory (Get-ParentDirectory $Go)
        $source = Join-Path $probe 'check.c'
        $object = Join-Path $probe 'check.o'
        [IO.File]::WriteAllLines($source,[string[]]@(
            '#include <stdlib.h>', '#include <string.h>', '#include <windows.h>',
            'int main(void) { return 0; }'
        ),[Text.Encoding]::ASCII)
        Write-Host "  Checking Windows headers and runtime/cgo: $Directory"
        Invoke-Native (Join-Path $Directory 'gcc.exe') @('-c','check.c','-o','check.o') $probe
        Require-File $object
        if ((Get-Item -LiteralPath $object).Length -eq 0) { throw 'Empty compiler probe output.' }
        Invoke-Native $Go @('build','runtime/cgo') $SourceDir
        Write-Host '  Compiler and CGO checks passed.' -ForegroundColor Green
        return $true
    } catch [System.Management.Automation.PipelineStoppedException] { throw }
      catch [OperationCanceledException] { throw }
      catch {
        Write-Warning "Compiler unusable at $Directory. Check the headers and path length. $($_.Exception.Message)"
        return $false
    } finally {
        $env:PATH = $savedPath
        $env:CC = $savedCC
        Remove-Item -LiteralPath $probe -Force -Recurse -ErrorAction Stop
    }
}

function Ensure-Mingw([string] $CacheRoot, [string] $GccVersion, [string] $BinutilsVersion, [string] $Go, [string] $SourceDir) {
    $ProgressPreference = 'SilentlyContinue'
    $candidates = @(Get-Command 'gcc.exe' -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object { Get-ParentDirectory $_.Source })
    $candidates += 'C:\mingw64\bin'
    $candidates += @(Get-ChildItem -LiteralPath $CacheRoot -Directory -Filter 'MinGW-*' | Where-Object { $_.Name -notlike '*.stage-*' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | Sort-Object { $_.FullName.Length }, Name | ForEach-Object { Join-Path $_.FullName 'mingw64\bin' })
    $failedBuild = $false
    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if (Test-Mingw $candidate $GccVersion $BinutilsVersion) {
            if (Test-MingwBuild $candidate $Go $SourceDir $CacheRoot) { return $candidate }
            $failedBuild = $true
        }
    }
    if ($NoInstall) { throw "No usable GCC $GccVersion / Binutils $BinutilsVersion (-NoInstall). Check compiler diagnostics above." }
    if ($failedBuild) { Write-Host 'Retaining the previous kit. Checking for a verified WinLibs archive to extract under a shorter name.' }
    Step "Resolving WinLibs GCC $GccVersion / Binutils $BinutilsVersion"
    $headers = @{ 'User-Agent' = 'Picocrypt-NG-Build-Bootstrapper'; Accept = 'application/vnd.github+json' }
    $pattern = '^winlibs-x86_64-posix-seh-gcc-' + [regex]::Escape($GccVersion) + '-mingw-w64ucrt-[0-9.]+-r[0-9]+\.zip$'
    for ($page = 1; ; $page++) {
        $response = Invoke-RestMethod -Uri "https://api.github.com/repos/brechtsanders/winlibs_mingw/releases?per_page=100&page=$page" -Headers $headers -UseBasicParsing -TimeoutSec 120
        $releases = @($response | ForEach-Object { $_ })
        Write-Host "  Release page $($page.ToString('N0')): $($releases.Count.ToString('N0')) entries"
        foreach ($release in $releases) {
            if ($release.draft -or $release.prerelease) { continue }
            # Release notes can reject a known mismatch before a large download.
            # They are not a substitute for probing the extracted compiler.
            $declared = [regex]::Matches([string]$release.body, '(?m)^- GNU Binutils[ \t]+([0-9.]+)[ \t]*\r?$')
            if ($declared.Count -eq 1 -and $declared[0].Groups[1].Value -cne $BinutilsVersion) { continue }
            foreach ($asset in @($release.assets | Where-Object { $_.name -match $pattern })) {
                if (-not $asset.PSObject.Properties['digest'] -or $asset.digest -notmatch '^sha256:([a-fA-F0-9]{64})$') { continue }
                $digest = $Matches[1]
                $name = [string]$asset.name
                $url = [string]$asset.browser_download_url
                if ($url -notmatch '^https://github\.com/brechtsanders/winlibs_mingw/releases/download/') { throw 'Unexpected WinLibs download URL.' }
                $destination = Join-Path $CacheRoot ('MinGW-' + $digest.Substring(0,16))
                $cached = Join-Path $destination 'mingw64\bin'
                if (Test-Path -LiteralPath $destination) {
                    Assert-SafeDirectory $destination
                    # All managed kits, including this directory, were checked above.
                    if ($failedBuild -and (Test-Mingw $cached $GccVersion $BinutilsVersion)) {
                        throw "The compact cache failed the build check: $destination. Try a short -BaseDir such as C:\PCTools. No existing files were removed."
                    }
                    continue
                }
                $downloads = [IO.Path]::Combine($CacheRoot,'downloads')
                $legacy = [IO.Path]::Combine($downloads,"$digest-$name")
                $zip = Get-CompactCacheFile $downloads $digest '.zip'
                if ($legacy.Length -lt 260 -and [IO.File]::Exists($legacy)) { $zip = $legacy }
                Download-Verified $url $zip $digest
                Write-Host "Using SHA-256 verified WinLibs archive: $zip"
                Step "Checking WinLibs package $name"
                $probeStage = New-StagingPath ([IO.Path]::GetDirectoryName($Destination)) '.kit-'
                $script:temporaryPaths.Add($probeStage)
                Extract-VerifiedZip $zip $probeStage 'mingw64\bin\gcc.exe'
                if (Test-Mingw (Join-Path $probeStage 'mingw64\bin') $GccVersion $BinutilsVersion) {
                    [IO.Directory]::Move($probeStage, $destination)
                    if (-not (Test-Mingw $cached $GccVersion $BinutilsVersion) -or
                        -not (Test-MingwBuild $cached $Go $SourceDir $CacheRoot)) {
                        throw "WinLibs failed validation at its final path: $destination. Review the compiler errors or retry with -BaseDir C:\PCTools."
                    }
                    return $cached
                }
                Write-Host 'Package does not match both required compiler versions; trying another release.'
            }
        }
        if ($releases.Count -lt 100) { break }
    }
    throw "No verified WinLibs ZIP matches GCC $GccVersion and Binutils $BinutilsVersion. Supply a compatible toolchain on PATH."
}

function Read-UniqueValue([string] $Content, [string] $Pattern, [string] $Description) {
    $found = [regex]::Matches($Content, $Pattern)
    if ($found.Count -ne 1) { throw "Cannot unambiguously resolve $Description from upstream (matches: $($found.Count))." }
    return $found[0].Groups[1].Value
}

function Find-NSIS([string] $Cached, [string] $Pattern) {
    $candidates = @(Get-Command 'makensis.exe' -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
    foreach ($directory in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
        if ($directory) { $candidates += Join-Path $directory 'NSIS\makensis.exe' }
    }
    foreach ($key in @('HKLM:\SOFTWARE\NSIS','HKLM:\SOFTWARE\WOW6432Node\NSIS','HKCU:\SOFTWARE\NSIS')) {
        if (Test-Path -LiteralPath $key) {
            $directory = (Get-Item -LiteralPath $key).GetValue('')
            if ($directory) { $candidates += Join-Path $directory 'makensis.exe' }
        }
    }
    $candidates += $Cached
    foreach ($exe in ($candidates | Select-Object -Unique)) {
        if (-not $exe -or -not (Test-Path -LiteralPath $exe -PathType Leaf)) { continue }
        try {
            $actual = Capture $exe @('-VERSION')
            if ($actual -match $Pattern) {
                Write-Host "NSIS: $actual ($exe)"
                return $exe
            }
            Write-Host "Skipping NSIS $actual ($exe): version mismatch."
        } catch { Write-Warning $_.Exception.Message }
    }
    return ''
}

function Ensure-NSIS([string] $CacheRoot, [string] $Root) {
    $content = [IO.File]::ReadAllText((Join-Path $Root '.github\scripts\install-nsis.ps1'))
    $url = Read-UniqueValue $content '(https://downloads\.sourceforge\.net/project/nsis/NSIS%203/[0-9.]+/nsis-[0-9.]+\.zip)' 'NSIS archive URL'
    $digest = Read-UniqueValue $content '\$expectedHash\s*=\s*[''\"]([a-fA-F0-9]{64})[''\"]' 'NSIS SHA-256'
    $version = Read-UniqueValue $url '/nsis-([0-9.]+)\.zip$' 'NSIS version'
    $destination = Join-Path $CacheRoot "NSIS-$version"
    $relative = "nsis-$version\makensis.exe"
    $cached = Join-Path $destination $relative
    $pattern = '^v?' + [regex]::Escape($version) + '(?:\s|$)'
    $zip = Join-Path $CacheRoot "downloads\nsis-$version.zip"
    $exe = Find-NSIS $cached $pattern
    if ($exe) { return $exe }
    if (Test-Path -LiteralPath $destination) { throw "Cached NSIS kit invalid: $destination" }
    if ($NoInstall) { throw "NSIS $version missing (-NoInstall)." }
    if (Test-Path -LiteralPath $zip -PathType Leaf) {
        Download-Verified $url $zip $digest
    } else {
        Ensure-Directory (Get-ParentDirectory $zip)
        $partial = New-DownloadStagingPath $zip
        $script:temporaryPaths.Add($partial)
        # Derive the project download route and mirror paths from the pinned URL.
        # SourceForge can reject a generic browser user agent with HTTP 403.
        $filePath = ([uri]$url).AbsolutePath
        $projectFile = $filePath.Substring('/project/nsis/'.Length)
        $urls = @(
            $url
            "https://sourceforge.net/projects/nsis/files/$projectFile/download"
            "https://netix.dl.sourceforge.net$filePath"
            "https://pilotfiber.dl.sourceforge.net$filePath"
        )
        $verified = $false
        foreach ($candidate in $urls) {
            Write-Host "Downloading NSIS: $candidate"
            try {
                Receive-DownloadFile -Uri $candidate -Path $partial -TimeoutSec 300 -SourceForge
                $stream = [IO.File]::OpenRead($partial)
                try {
                    $header = New-Object byte[] 4
                    $count = $stream.Read($header, 0, 4)
                } finally { $stream.Dispose() }
                if ($count -ne 4 -or [BitConverter]::ToString($header) -ne '50-4B-03-04') {
                    throw "Response is not a ZIP archive (signature: $([BitConverter]::ToString($header)))."
                }
                $actual = (Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash
                if ($actual -ine $digest) { throw "ZIP checksum mismatch: expected $digest; actual $actual" }
                [IO.File]::Move($partial, $zip)
                $verified = $true
                break
            } catch {
                if ($_.Exception -is [OperationCanceledException] -or $_.Exception -is [System.Management.Automation.PipelineStoppedException]) { throw }
                if (-not (Test-ToolUnavailable $_.Exception) -and $_.Exception.Message -notmatch '^(HTTP [45]\d\d|Response is not a ZIP archive)') { throw }
                Write-Warning $_.Exception.Message
                Write-Host ''
            } finally {
                if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Force }
            }
        }
        if (-not $verified) {
            if ($NoInstall) { throw 'NSIS unavailable (-NoInstall).' }
            Install-FallbackPackage 'NSIS.NSIS' $version -AutoArchitecture
            $exe = Find-NSIS $cached $pattern
            if (-not $exe) { throw "NSIS $version unavailable after WinGet installation." }
            return $exe
        }
    }
    Step "Extracting portable NSIS $version"
    Extract-VerifiedZip $zip $destination $relative
    if ((Capture $cached @('-VERSION')) -notmatch $pattern) { throw 'Extracted NSIS has unexpected version.' }
    return $cached
}

function Ensure-UPX([string] $CacheRoot, [string] $Root) {
    $content = [IO.File]::ReadAllText((Join-Path $Root '.github\actions\build-windows\action.yml'))
    $url = Read-UniqueValue $content '(https://github\.com/upx/upx/releases/download/v[0-9.]+/upx-[0-9.]+-win64\.zip)' 'UPX archive URL'
    $digest = Read-UniqueValue $content '(?m)^\s*UPX_SHA256:\s*([a-fA-F0-9]{64})\s*$' 'UPX SHA-256'
    $version = Read-UniqueValue $url '/upx-([0-9.]+)-win64\.zip$' 'UPX version'
    $destination = Join-Path $CacheRoot "UPX-$version"
    $relative = "upx-$version-win64\upx.exe"
    $cached = Join-Path $destination $relative
    $pattern = '^upx\s+' + [regex]::Escape($version) + '(?:\s|$)'
    $candidates = @(Get-Command 'upx.exe' -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
    $candidates += $cached
    foreach ($exe in ($candidates | Select-Object -Unique)) {
        if (-not $exe -or -not (Test-Path -LiteralPath $exe -PathType Leaf)) { continue }
        try { if ((Capture $exe @('--version')) -match $pattern) { return $exe } } catch { Write-Verbose $_.Exception.Message }
    }
    if (Test-Path -LiteralPath $destination) { throw "Cached UPX kit invalid: $destination" }
    if ($NoInstall) { throw "UPX $version missing (-NoInstall)." }
    $zip = Join-Path $CacheRoot "downloads\upx-$version-win64.zip"
    Download-Verified $url $zip $digest
    Extract-VerifiedZip $zip $destination $relative
    if ((Capture $cached @('--version')) -notmatch $pattern) { throw 'Extracted UPX has unexpected version.' }
    return $cached
}

function Set-BuildCompiler([string] $MingwBin, [string] $GoBin) {
    # Both windres and CGO parse compiler command lines separately from PowerShell.
    # A single executable name avoids nested quoting of paths containing spaces.
    Require-File (Join-Path $MingwBin 'gcc.exe')
    $separator = [IO.Path]::PathSeparator
    $env:PATH = $MingwBin + $separator + $GoBin + $separator + $env:PATH
    $env:CC = 'gcc.exe'
}

function Invoke-ResourceCompiler([string] $MingwBin, [string] $ResourceDir, [string] $Output) {
    $windres = Join-Path $MingwBin 'windres.exe'
    $gcc = Join-Path $MingwBin 'gcc.exe'
    Require-File $gcc
    # Windows can search the current directory before PATH.
    if (Test-Path -LiteralPath (Join-Path $ResourceDir 'gcc.exe')) {
        throw "Unexpected gcc.exe in the resource directory: $ResourceDir"
    }
    $resolved = Get-Command 'gcc.exe' -CommandType Application -ErrorAction Stop | Select-Object -First 1
    if ($resolved.Source -ine $gcc) { throw "Expected $gcc but resolved $($resolved.Source)" }
    $options = @(
        '--input', 'gui_resources.rc', '--output', $Output,
        '--output-format=coff', '--target=pe-x86-64',
        '--preprocessor=gcc.exe',
        '--preprocessor-arg=-E', '--preprocessor-arg=-xc', '--preprocessor-arg=-DRC_INVOKED'
    )
    Invoke-Native $windres $options $ResourceDir
    Require-File $Output
}

function Build-GUI([string] $Root, [string] $Go, [string] $MingwBin, [string] $Output, [string] $Version) {
    Step 'Compiling Windows GUI resources and application'
    Assert-SafeDirectory (Join-Path $Root 'src\cmd\picocrypt')
    $object = Join-Path $Root 'src\cmd\picocrypt\gui_windows_amd64.syso'
    if (Test-Path -LiteralPath $object) { throw "Refusing to replace existing resource object: $object" }
    $scratch = New-StagingPath $script:cacheRoot '.resources-'
    $script:temporaryPaths.Add($scratch)
    [void] (New-Item -ItemType Directory -Path $scratch)
    $compiled = Join-Path $scratch 'resources.syso'
    Invoke-ResourceCompiler $MingwBin (Join-Path $Root 'dist\windows') $compiled
    [IO.File]::Move($compiled, $object)
    try {
        Invoke-Native $Go @('build','-v','-tags','migrated_fynedo','-ldflags','-s -w -H=windowsgui -extldflags=-static','-o',$Output,'./cmd/picocrypt') (Join-Path $Root 'src')
        Require-File $Output
        $versionInfo = [Diagnostics.FileVersionInfo]::GetVersionInfo($Output)
        if ($versionInfo.ProductName -cne 'Picocrypt NG' -or $versionInfo.FileVersion -cne $Version) {
            throw "Unexpected executable metadata: ProductName=$($versionInfo.ProductName), FileVersion=$($versionInfo.FileVersion), expected $Version"
        }
    } finally {
        Remove-Item -LiteralPath $object -Force -ErrorAction Stop
    }
}

function Build-CLI([string] $Root, [string] $Go, [string] $Output) {
    Step 'Compiling Windows CLI'
    Invoke-Native $Go @('build','-v','-tags','cli','-ldflags','-s -w -extldflags=-static','-o',$Output,'./cmd/picocrypt') (Join-Path $Root 'src')
    Require-File $Output
}

function Select-BuildTarget {
    $choice = Read-BuildSelection @('Portable GUI','CLI only','Portable GUI + CLI','NSIS installer only','All (GUI + CLI + NSIS installer)')
    return @('Exit','GUI','CLI','Both','Installer','All')[[int]$choice]
}

function Assert-BuildExecutable($Artifact) {
    if ($Artifact.PSIsContainer -or ($Artifact.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Expected a regular executable: $($Artifact.FullName)"
    }
    if ($Artifact.Length -lt 1024) { throw "Unexpectedly small output: $($Artifact.Name)" }
    $stream = [IO.File]::OpenRead($Artifact.FullName)
    try {
        if ($stream.ReadByte() -ne 0x4D -or $stream.ReadByte() -ne 0x5A) { throw "Invalid executable header: $($Artifact.Name)" }
    } finally { $stream.Dispose() }
}

function Invoke-TargetBuild([string] $Mode, [string] $Root, [string] $Stage, [string] $Version,
                            [string] $Go, [string] $MingwBin, [string] $Makensis, [string] $Upx) {
    # NSIS consumes both applications. Only All publishes them alongside Setup.
    $work = $Stage
    if ($Mode -eq 'Installer') {
        $work = New-StagingPath (Get-ParentDirectory $Stage) '.work-'
        [void](New-Item -ItemType Directory -Path $work -ErrorAction Stop)
    }
    try {
        $gui = Join-Path $work 'Picocrypt-NG-portable.exe'
        $cli = Join-Path $work 'Picocrypt-NG-cli.exe'
        $payload = @()
        if ($Mode -in @('GUI','Both','All','Installer')) {
            Build-GUI $Root $Go $MingwBin $gui $Version
            $payload += $gui
        }
        if ($Mode -in @('CLI','Both','All','Installer')) {
            Build-CLI $Root $Go $cli
            $payload += $cli
        }
        if ($Upx) {
            Step 'Compressing executables with verified UPX'
            foreach ($file in $payload) { Invoke-Native $Upx @('--lzma',$file) }
        }
        if ($Mode -in @('All','Installer')) {
            foreach ($file in $payload) { Assert-BuildExecutable (Get-Item -LiteralPath $file -Force) }
            Build-Installer $Root $Makensis $work $Version
            if ($Mode -eq 'Installer') {
                $setup = 'Picocrypt-NG-Setup.exe'
                [IO.File]::Move((Join-Path $work $setup),(Join-Path $Stage $setup))
            }
        }
    } finally {
        if ($Mode -eq 'Installer') { Clear-BuildTemporaryPath $work }
    }
}

function Build-Installer([string] $Root, [string] $Makensis, [string] $Stage, [string] $Version) {
    Step 'Building NSIS installer using upstream installer.nsi'
    Assert-SafeDirectory (Join-Path $Root 'src')
    Assert-SafeDirectory (Join-Path $Root 'dist\windows')
    $inputs = @(
        @{ Destination = (Join-Path $Root 'src\Picocrypt-NG-portable.exe'); Source = (Join-Path $Stage 'Picocrypt-NG-portable.exe') },
        @{ Destination = (Join-Path $Root 'src\Picocrypt-NG-cli.exe'); Source = (Join-Path $Stage 'Picocrypt-NG-cli.exe') }
    )
    $generated = Join-Path $Root 'dist\windows\Picocrypt-NG-Setup.exe'
    $changes = New-Object System.Collections.ArrayList
    $scratch = New-StagingPath $script:cacheRoot '.nsis-backup-'
    $script:temporaryPaths.Add($scratch)
    [void] (New-Item -ItemType Directory -Path $scratch)
    try {
        $paths = @($inputs | ForEach-Object { $_.Destination }) + @($generated)
        for ($i = 0; $i -lt $paths.Count; $i++) {
            $path = $paths[$i]
            $backup = Join-Path $scratch "$i.backup"
            if (Test-Path -LiteralPath $path) {
                $existing = Get-Item -LiteralPath $path -Force
                if ($existing.PSIsContainer -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw "Refusing to replace non-regular installer artifact: $path"
                }
                Move-Item -LiteralPath $path -Destination $backup -ErrorAction Stop
                [void] $changes.Add(@{ Destination = $path; Backup = $backup })
            } else {
                [void] $changes.Add(@{ Destination = $path; Backup = '' })
            }
        }
        foreach ($input in $inputs) {
            Require-File $input.Source
            Copy-Item -LiteralPath $input.Source -Destination $input.Destination -ErrorAction Stop
        }
        $installer = Join-Path $Root 'dist\windows\installer.nsi'
        Invoke-Native $Makensis @('-WX','-V4',"-DVERSION=$Version",$installer) $Root
        Require-File $generated
        $bytes = (Get-Item -LiteralPath $generated).Length
        if ($bytes -lt 1MB -or $bytes -gt 100MB) { throw "Installer suspicious size: $($bytes.ToString('N0')) bytes" }
        Copy-Item -LiteralPath $generated -Destination (Join-Path $Stage 'Picocrypt-NG-Setup.exe') -ErrorAction Stop
    } finally {
        $recoveryErrors = New-Object System.Collections.Generic.List[string]
        foreach ($change in $changes) {
            try {
                if (Test-Path -LiteralPath $change.Destination) {
                    $current = Get-Item -LiteralPath $change.Destination -Force
                    if ($current.PSIsContainer -or ($current.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                        throw "Refusing to remove non-regular recovery path: $($change.Destination)"
                    }
                    Remove-Item -LiteralPath $change.Destination -Force -ErrorAction Stop
                }
                if ($change.Backup) {
                    Move-Item -LiteralPath $change.Backup -Destination $change.Destination -ErrorAction Stop
                }
            } catch {
                $recoveryErrors.Add("$($change.Destination): $($_.Exception.Message)")
            }
        }
        if ($recoveryErrors.Count -gt 0) {
            [void] $script:temporaryPaths.Remove($scratch)
            throw "Could not restore pre-existing source artifacts; backups are retained in $scratch. $($recoveryErrors -join '; ')"
        }
    }
}

function Resolve-BuildOutput([string] $SourceRoot, [string] $Parent, [bool] $Standalone, [string] $Override) {
    if ($Override) { return [pscustomobject]@{ InCheckout=$false; Path=(Resolve-FullPath $Override) } }
    if ($Standalone) { return [pscustomobject]@{ InCheckout=$false; Path=(Join-Path $Parent 'Picocrypt-NG-build') } }
    return [pscustomobject]@{ InCheckout=$true; History=(Join-Path $Parent 'Picocrypt-NG-build'); Path=(Join-Path $SourceRoot 'src') }
}

# Only move validated, staged artifacts. Never clean the checkout's output
# directory. Preserve colliding names and roll the batch back on failure.
function Publish-CheckoutFiles([string] $Stage, [string] $Directory, [string] $InstallerDirectory = '') {
    # Staging and history share the external build root, outside the source.
    $parent = Split-Path -Parent $Stage
    Assert-SafeDirectory $parent
    $history = Get-BuildOutputPath $parent
    $manifest = Join-Path $Stage 'build-info.txt'
    $report = Join-Path $history 'build-info.txt'
    $previous = Join-Path $history 'previous'
    $info = Get-Item -LiteralPath $manifest -Force -ErrorAction Stop
    if ($info.PSIsContainer -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Invalid build manifest.' }
    New-Item -ItemType Directory -Path $history -ErrorAction Stop | Out-Null
    $moves = [Collections.Generic.Stack[object]]::new()
    try {
        foreach ($item in @(Get-ChildItem -LiteralPath $Stage -Force)) {
            if ($item.Name -eq 'build-info.txt') { continue }
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected link: $($item.FullName)" }
            $folder = if ($InstallerDirectory -and $item.Name -eq 'Picocrypt-NG-Setup.exe') { $InstallerDirectory } else { $Directory }
            Assert-SafeDirectory $folder
            [void][IO.Directory]::CreateDirectory($folder)
            $dest = Join-Path $folder $item.Name
            if (Test-Path -LiteralPath $dest) {
                $prior = Get-Item -LiteralPath $dest -Force
                if ($prior.PSIsContainer -ne $item.PSIsContainer -or ($prior.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw "Incompatible output path: $dest"
                }
                [void][IO.Directory]::CreateDirectory($previous)
                $saved = Join-Path $previous $item.Name
                if ($item.PSIsContainer) { [IO.Directory]::Move($dest,$saved) } else { [IO.File]::Move($dest,$saved) }
                $moves.Push(@{ From=$saved; To=$dest; Folder=$item.PSIsContainer })
            }
            if ($item.PSIsContainer) { [IO.Directory]::Move($item.FullName,$dest) } else { [IO.File]::Move($item.FullName,$dest) }
            $moves.Push(@{ From=$dest; To=$item.FullName; Folder=$item.PSIsContainer })
        }
        [IO.File]::Move($manifest,$report)
    } catch {
        while ($moves.Count) {
            $move = $moves.Pop()
            try {
                if ($move.Folder) { [IO.Directory]::Move($move.From,$move.To) } else { [IO.File]::Move($move.From,$move.To) }
            } catch { Write-Warning "Could not restore $($move.To) from $($move.From): $($_.Exception.Message)" }
        }
        throw
    }
    Write-Host "Build report: $report"
    if (Test-Path -LiteralPath $previous) { Write-Host "Previous files: $previous" }
}

function Publish-Build([string] $Root, [string] $Stage, [string] $Final, [string] $Version, [string] $Go, [string] $Gcc, [string] $Mode) {
    Step 'Validating artifacts and writing build manifest'
    $artifacts = @(Get-ChildItem -LiteralPath $Stage -Force | Sort-Object Name)
    foreach ($entry in $artifacts) {
        if ($entry.PSIsContainer -or ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Unexpected staging entry: $($entry.Name)"
        }
    }
    $expected = @()
    if ($Mode -in @('GUI','Both','All')) { $expected += 'Picocrypt-NG-portable.exe' }
    if ($Mode -in @('CLI','Both','All')) { $expected += 'Picocrypt-NG-cli.exe' }
    if ($Mode -in @('All','Installer')) { $expected += 'Picocrypt-NG-Setup.exe' }
    if (Compare-Object @($expected | Sort-Object) @($artifacts | ForEach-Object { $_.Name })) {
        throw 'Generated executable set does not match the selected targets.'
    }
    $metadata = @(
        'Picocrypt NG build bootstrapper',
        "Source: $Root",
        "Version: $Version",
        "Targets: $Mode",
        "Go: $(Capture $Go @('version'))",
        "GCC: $(Capture $Gcc @('-dumpfullversion'))",
        "Binutils: $((Capture (Join-Path (Get-ParentDirectory $Gcc) 'windres.exe') @('--version')) -split '\r?\n' | Select-Object -First 1)",
        "UPX compression: $([bool]$Compress)",
        "Build timestamp UTC: $([DateTime]::UtcNow.ToString('o'))"
    )
    $git = Find-Exe 'git.exe'
    if ($git -and (Test-Path -LiteralPath (Join-Path $Root '.git'))) {
        try { $metadata += "Commit: $(Capture $git @('-C',$Root,'rev-parse','HEAD'))" }
        catch { Write-Verbose $_.Exception.Message }
    }
    foreach ($artifact in $artifacts) {
        Assert-BuildExecutable $artifact
        $hash = (Get-FileHash -LiteralPath $artifact.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $metadata += "$($artifact.Name): $($artifact.Length.ToString('N0')) bytes; SHA256=$hash"
    }
    [IO.File]::WriteAllLines((Join-Path $Stage 'build-info.txt'), [string[]]$metadata, ([System.Text.UTF8Encoding]::new($false)))
    if ($checkoutOutput) {
        Publish-CheckoutFiles $Stage $Final (Join-Path $Root 'dist\windows')
    } else { [IO.Directory]::Move($Stage, $Final) }
    Step 'Build completed'
    Write-Host "Output: $Final" -ForegroundColor Green
    foreach ($artifact in $artifacts) {
        $parent = if ($checkoutOutput -and $artifact.Name -eq 'Picocrypt-NG-Setup.exe') { Join-Path $Root 'dist\windows' } else { $Final }
        Write-Host "  $(Join-Path $parent $artifact.Name)"
    }
}

try {
    if (-not [Environment]::Is64BitProcess -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
        throw 'This bootstrapper requires 64-bit Windows PowerShell 5.1+ on Windows 10/11.'
    }
    if ([Environment]::OSVersion.Version.Build -lt 10240) { throw 'Windows 10 or later is required.' }
    [Net.ServicePointManager]::SecurityProtocol = $script:originalTls -bor [Net.SecurityProtocolType]::Tls12

    if ($AssumeYes -and -not $PSBoundParameters.ContainsKey('Targets')) { throw '-AssumeYes requires -Targets.' }
    $scriptRoot = $PSScriptRoot
    $standalone = $false
    if ($RepoDir) {
        $root = Resolve-FullPath $RepoDir
    } elseif (Test-Path -LiteralPath (Join-Path $scriptRoot 'src\go.mod')) {
        $root = $scriptRoot
    } else {
        $standalone = $true
        $root = Join-Path $scriptRoot 'Picocrypt-NG'
    }
    $storageRoot = if ($standalone) { $scriptRoot } else { Get-ParentDirectory $root }
    $script:cacheRoot = if ($BaseDir) { Resolve-FullPath $BaseDir } else { Join-Path $storageRoot 'Picocrypt-NG-toolchain' }
    $layout = Resolve-BuildOutput $root $storageRoot $standalone $DistDir
    $checkoutOutput = $layout.InCheckout
    $outputRoot = $layout.Path
    if (-not $standalone -and $UpdateSource) { throw '-UpdateSource cannot modify an existing checkout.' }
    if ((Is-Within $script:cacheRoot $root) -or (-not $checkoutOutput -and (Is-Within $outputRoot $root)) -or
        (Is-Within $root $script:cacheRoot) -or (Is-Within $root $outputRoot)) {
        throw 'Source, toolchain and output directories must be separate, non-nested paths.'
    }
    if ((Is-Within $script:cacheRoot $outputRoot) -or (Is-Within $outputRoot $script:cacheRoot)) {
        throw 'Toolchain and output directories must not overlap.'
    }
    foreach ($path in @($root,$script:cacheRoot,$outputRoot)) { Assert-SafeDirectory $path }
    $stageParent = $outputRoot
    if ($checkoutOutput) {
        $stageParent = $layout.History
        Assert-SafeDirectory $stageParent
        foreach ($other in @($root,$script:cacheRoot)) {
            if ((Is-Within $stageParent $other) -or (Is-Within $other $stageParent)) {
                throw "Checkout history must be separate from source and toolchain: $stageParent"
            }
        }
    }
    if (-not $PSBoundParameters.ContainsKey('Targets')) {
        if ([Console]::IsInputRedirected) { throw 'Interactive target selection requires a console. Specify -Targets.' }
        $Targets = Select-BuildTarget
        if ($Targets -eq 'Exit') { $script:wasCancelled = $true; exit 0 }
    }
    $needsInstaller = $Targets -in @('All','Installer')
    if ($checkoutOutput -and $Targets -eq 'Installer') {
        $outputRoot = Join-Path $root 'dist\windows'
        Assert-SafeDirectory $outputRoot
    }
    $mode = if ($standalone) { 'Standalone' } else { 'Existing checkout' }
    Step 'Picocrypt NG - Build configuration'
    Write-Host "Source        : $root"
    Write-Host "Source mode   : $mode"
    Write-Host "Toolchain     : $($script:cacheRoot)"
    Write-Host "Output        : $outputRoot"
    if ($checkoutOutput) { Write-Host "History       : $stageParent" }
    if ($checkoutOutput -and $Targets -eq 'All') { Write-Host "Installer     : $(Join-Path $root 'dist\windows')" }
    Write-Host "Target        : $Targets (x64)"
    Write-Host "UPX           : $([bool]$Compress)"
    Write-Host "Update        : $([bool]$UpdateSource)"
    if ($needsInstaller) { Write-Host 'NSIS          : Reuse existing compiler or verified portable ZIP first' }
    Write-Host "Install       : $(-not $NoInstall)"
    if (-not $NoInstall) { Write-Host 'Fallback      : WinGet if portable tools are unavailable (includes WinGet setup if needed).' }
    if (-not $AssumeYes) {
        if ([Console]::IsInputRedirected) { throw 'Confirmation requires a console. Specify -Targets and -AssumeYes.' }
        $answer = Read-MenuChoice 'Continue? [Y/N]' @('Y','N')
        if ($answer -ieq 'N') { Write-Host 'Build cancelled.'; $script:wasCancelled = $true; exit 0 }
    }

    if (-not $script:wasCancelled) {
        Ensure-Directory $script:cacheRoot
        Ensure-Directory $outputRoot
        $cacheLock = Acquire-Lock (Join-Path $script:cacheRoot '.bootstrapper.lock')
        $sourceLock = Get-SourceLock $root 'Picocrypt-NG-Build-Bootstrapper'
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
        $consoleEncodingChanged = $true
        # Do not let user Go settings select another toolchain or workspace.
        $env:GOTOOLCHAIN = 'local'
        $env:GOROOT = $null
        $env:GOENV = 'off'
        $env:GOWORK = 'off'
        $env:GOFLAGS = '-mod=readonly'
        Ensure-Source $root $standalone ([bool]$UpdateSource)
        Validate-Source $root
        Step 'Reading upstream requirements'
        $goVersion = Get-RequiredGoVersion $root
        $version = [IO.File]::ReadAllText((Join-Path $root 'VERSION')).Trim()
        if ($version -notmatch '^\d+\.\d+(?:\.\d+)?$') { throw "Unexpected VERSION value: $version" }
        $requirements = Read-ResourceRequirements $root
        Write-Host "Source version: $version"
        Write-Host "Go            : $goVersion"
        Write-Host "GCC           : $($requirements.GCC)"
        Write-Host "Binutils      : $($requirements.Binutils)"
        $go = Ensure-Go $goVersion $script:cacheRoot
        $env:GOROOT = Resolve-FullPath (Join-Path (Get-ParentDirectory $go) '..')
        $env:CGO_ENABLED = '1'
        $env:GOOS = 'windows'
        $env:GOARCH = 'amd64'
        $env:GOAMD64 = 'v1'
        $env:GOTOOLCHAIN = 'local'
        $env:GOCACHE = Join-Path $script:cacheRoot 'go-cache'
        $env:GOMODCACHE = Join-Path $script:cacheRoot 'go-mod-cache'
        Ensure-Directory $env:GOCACHE
        Ensure-Directory $env:GOMODCACHE

        $mingwBin = Ensure-Mingw $script:cacheRoot $requirements.GCC $requirements.Binutils $go (Join-Path $root 'src')
        $makensis = ''
        if ($needsInstaller) { $makensis = Ensure-NSIS $script:cacheRoot $root }
        $upx = ''
        if ($Compress) { $upx = Ensure-UPX $script:cacheRoot $root }

        Set-BuildCompiler $mingwBin (Get-ParentDirectory $go)

        Assert-SafeDirectory $stageParent
        [void][IO.Directory]::CreateDirectory($stageParent)
        $stage = New-StagingPath $stageParent '.staging-'
        [void] (New-Item -ItemType Directory -Path $stage -ErrorAction Stop)
        $script:temporaryPaths.Add($stage)
        $modulePath = Join-Path $root 'src\go.mod'
        $sumPath = Join-Path $root 'src\go.sum'
        $moduleHash = (Get-FileHash -LiteralPath $modulePath -Algorithm SHA256).Hash
        $sumHash = (Get-FileHash -LiteralPath $sumPath -Algorithm SHA256).Hash
        Step 'Downloading and verifying Go module dependencies'
        Invoke-Native $go @('mod','download') (Join-Path $root 'src')
        Invoke-Native $go @('mod','verify') (Join-Path $root 'src')
        if ((Get-FileHash -LiteralPath $modulePath -Algorithm SHA256).Hash -cne $moduleHash -or
            (Get-FileHash -LiteralPath $sumPath -Algorithm SHA256).Hash -cne $sumHash) {
            throw 'Go module manifests changed during dependency preparation; compilation cancelled.'
        }
        Invoke-TargetBuild $Targets $root $stage $version $go $mingwBin $makensis $upx
        if ((Get-FileHash -LiteralPath $modulePath -Algorithm SHA256).Hash -cne $moduleHash -or
            (Get-FileHash -LiteralPath $sumPath -Algorithm SHA256).Hash -cne $sumHash) {
            throw 'Go module manifests changed during the build; distribution not published.'
        }
        $final = if ($checkoutOutput) { $outputRoot } else { Get-BuildOutputPath $outputRoot }
        Publish-Build $root $stage $final $version $go (Join-Path $mingwBin 'gcc.exe') $Targets
        $script:success = $true
    }
} catch {
    Write-BuildFailure $_
} finally {
    foreach ($temporary in $script:temporaryPaths) { Clear-BuildTemporaryPath $temporary }
    if ($null -ne $sourceLock) { $sourceLock.Dispose() }
    if ($null -ne $cacheLock) { $cacheLock.Dispose() }
    if ($consoleEncodingChanged) { [Console]::OutputEncoding = $script:originalConsoleOutputEncoding }
    $env:Path = $script:originalPath
    foreach ($pair in $script:originalEnvironment.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable($pair.Key, $pair.Value, 'Process')
    }
    [Net.ServicePointManager]::SecurityProtocol = $script:originalTls
    Wait-BuildExit ($NoPause -or $script:wasCancelled)
}
if (-not $script:success -and -not $script:wasCancelled) { exit 1 }
exit 0
