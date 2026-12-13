<p align="center">
  <a href="https://github.com/Picocrypt-NG/Picocrypt-NG">
    <img src="images/banner.png" alt="Picocrypt NG" />
  </a>
</p>

# Picocrypt NG Build Bootstrapper

## Overview

This repository provides [`src/picocrypt_ng_build_bootstrapper.ps1`](src/picocrypt_ng_build_bootstrapper.ps1), a standalone, interactive PowerShell script designed to automate the entire [Picocrypt NG](https://github.com/Picocrypt-NG/Picocrypt-NG) build process for 64-bit Windows, from obtaining the source code, preparing the build environment and installing missing dependencies to compiling the GUI and CLI applications and generating the corresponding NSIS installer.

You can download and run the script on its own: it automatically clones the official Picocrypt NG `main` branch if no local source checkout is available beside it. Alternatively, place it in an existing Picocrypt NG repository root or specify `-RepoDir` to build that particular checkout.

It complements the official [`build-windows-gui.ps1`](https://github.com/Picocrypt-NG/Picocrypt-NG/blob/main/.github/scripts/build-windows-gui.ps1) script and follows the Windows build and packaging configuration used by the upstream [Windows build action](https://github.com/Picocrypt-NG/Picocrypt-NG/blob/main/.github/actions/build-windows/action.yml).

## Dependency recovery

Public file transfers can switch from `curl.exe` to foreground BITS and then `Invoke-WebRequest` on recoverable network or HTTP errors. Cancellation and failed integrity checks do not authorize installation.

Reuse working Git or cached MinGit first. If the GitHub API is unavailable, read MinGit metadata from Scoop Main and verify the official GitHub archive. If portable acquisition is unavailable, install Git for Windows via WinGet.

Only All needs NSIS. If all portable mirrors are unavailable, request the exact upstream version from WinGet and verify the compiler.

When a package requires WinGet, the script checks the client, tries to register App Installer, then uses `Microsoft.WinGet.Client` to install or repair WinGet and verifies it again. This may install the NuGet provider and the module from PowerShell Gallery for the current user. `-NoInstall` blocks these changes. Windows policies or missing AppX components can prevent setup.

## Motivation

I wanted to build Picocrypt NG from the latest commits without having to wait for another official release or remember the environment setup and packaging commands every time.

Rather than manually setting up Go, resolving compiler and packaging dependencies and running the individual build commands, I developed this script to automate the entire process and keep previous builds separate from the source checkout.

My goal is a convenient and repeatable build experience: select the desired distribution, let the script handle the necessary setup and compilation, and obtain the resulting executables without manually installing the build tools.

See also my other [Build Bootstrapper projects](https://github.com/ElektroStudios?tab=repositories&q=Bootstrapper) for a similar approach to Windows build automation.

## Screenshots

<p align="center">
  <img src="./images/screenshot_01.png" width="48%" alt="01" />
  <img src="./images/screenshot_02.png" width="48%" alt="02" />
</p>

<p align="center">
  <img src="./images/screenshot_03.png" width="48%" alt="03" />
  <img src="./images/screenshot_04.png" width="48%" alt="04" />
</p>

## Features

### Automatic source acquisition

- **Standalone mode:** Clones the official `https://github.com/Picocrypt-NG/Picocrypt-NG.git` repository at the `main` branch into a `Picocrypt-NG` subdirectory alongside the script. New clones retain Git history and tags and initialize submodules.
- **Existing checkout mode:** Builds the checkout containing the separately downloaded script or the checkout specified with `-RepoDir`, without automatically updating or changing its branch.
- **Explicit source updates:** Reuses the standalone checkout by default, after checking its repository root, origin and branch. `-UpdateSource` fetches and fast-forwards a clean official clone without resetting, discarding changes or switching branches.

### Interactive build configuration

The script checks workspace paths before target selection. Type the option number and press **Enter**. Enter **0** to exit. Confirm with **Y** or **N** followed by **Enter**. Empty or invalid input repeats the prompt.

| Target | Output |
| --- | --- |
| GUI | Portable GUI executable. |
| CLI | Command-line executable. |
| Both | Portable GUI and CLI executables. |
| All | Portable GUI, CLI and NSIS installer. |

- Displays the configuration and requests Y/N confirmation before provisioning tools or obtaining source code.
- Supports explicit `-Targets` (also `-Target`), `-AssumeYes` and `-NoPause` for automation.
- Supports optional UPX compression with `-Compress`; compression is disabled by default.

### Automatic dependency detection and installation

| Dependency | Resolution |
| --- | --- |
| Git | Reuses working Git or caches verified [MinGit](https://github.com/git-for-windows/git/releases) in the toolchain directory when required. |
| Go | Reads the exact Go version from the upstream Windows build action and checks it against the minimum and any supported toolchain directive in `src/go.mod`. Reuses compatible Windows x64 installations or cached distributions; otherwise downloads the official ZIP and verifies its SHA-256 against the Go release index. |
| MinGW-w64 / GCC / Binutils | Extracts exact GCC and Binutils requirements from the upstream GUI build script. Checks installed compilers and reusable caches, or discovers matching WinLibs assets through the GitHub Releases API. Filters known Binutils mismatches using release metadata, verifies the published SHA-256 and probes GCC, the Windows x64 target and windres after extraction. |
| NSIS | Needed only for `All`. Reads the archive URL, version and SHA-256 from the upstream NSIS provisioning script. Reuses an exact-version installation or extracted cache, then verifies and extracts the official ZIP locally if needed. WinGet can install the exact version if all mirrors are unavailable. |
| UPX | Needed only with `-Compress`. Reads the exact version, archive URL and SHA-256 from the upstream Windows build action; reuses a matching tool or downloads the verified ZIP. |
| Go modules | Uses `go mod download` and `go mod verify` with persistent build and module caches. |

Requirements are derived from the selected checkout, not from hardcoded current release numbers. The `go` directive is a minimum requirement, while the supported literal CI Go pin and the compiler versions checked by upstream are exact versions for this build. Unsupported or ambiguous declarations fail explicitly. WinLibs downloads use stable x64 POSIX/SEH/UCRT ZIP assets and require a published asset digest. Candidate release notes are used to reject known mismatches, never to replace actual executable validation.

New WinLibs toolchains are staged and probed before being moved into the reusable cache. Go, NSIS and UPX cache directories are versioned; WinLibs cache names include the archive identity and a digest prefix. Downloaded archives are also retained for reuse. Incompatible existing caches are not silently overwritten. Git and NSIS provisioning use portable packages.

### Automated compilation and application deployment

- Compiles the upstream `gui_resources.rc` using windres to embed the GUI icons, manifest and version metadata, then builds the GUI using the upstream `migrated_fynedo` build tag and Windows GUI linker flags.
- Builds the CLI with the upstream `cli` tag and static linker flags. Both targets use the Windows x64 CGO configuration, including GCC.
- Checks the GUI product name and file version against the upstream `VERSION` file before optional compression. Removes the temporary resource object after compilation; refuses to replace a pre-existing resource object.
- Optionally compresses the generated GUI and CLI executables with UPX before packaging the installer.
- Uses the unmodified upstream `dist/windows/installer.nsi` to create the unsigned NSIS installer. Temporarily backs up existing source-tree binaries and restores them after packaging; retains backups if restoration fails.
- Checks the expected output set, file sizes and executable MZ headers, then records artifact sizes, SHA-256 checksums, toolchain information and source metadata in `build-info.txt`.
- In standalone mode or with `-DistDir`, publishes a new timestamped output directory only after all selected outputs have passed validation. Previous builds are not overwritten.

### Download progress

Verified ZIP files are extracted with .NET. The progress bar counts entries and refreshes at most twice per second, plus completion. If the extractor encounters a recoverable error, the script clears its temporary output and retries once using Windows PowerShell's `Expand-Archive`. The retry displays a status message without per-file updates. Cancellation, rejected archive paths and checksum failures stop extraction.

The script prefers `curl.exe` for Go, WinLibs, UPX and the portable NSIS ZIP. Its progress meter shows transfer speed and, when the total size is known, an estimated time remaining. If curl is unavailable, the script tries foreground BITS and then `Invoke-WebRequest` with its progress display disabled locally. A curl error is reported without restarting the transfer through another tool.

The script still checks SHA-256 before extraction. SourceForge can return HTML instead of a ZIP. The script can try another endpoint in that case, but a ZIP with an incorrect checksum stops the build.

### Reliability and minimal side effects

- Prefers compatible installed tools, then reusable extracted caches, before downloading or installing missing tools.
- Reuses the downloaded tool archives, Go build cache and Go module cache. `go mod download` and `go mod verify` still run; the cache avoids unnecessary downloads and Go can reuse previous compilation work.
- Uses unique staging directories and exclusive locks per cache and source path to prevent concurrent bootstrapper runs from modifying the same checkout or cache. Source locks are stored under `%LOCALAPPDATA%\Picocrypt-NG-Build-Bootstrapper\locks`.
- Requires a separate toolchain cache and non-nested external output paths. The script rejects junctions and symbolic links in their directory paths. Cleans its own staging paths without deleting previous distributions.
- Keeps PATH, selected Go environment variables, TLS settings and temporary UTF-8 console output scoped to the process and restores them on exit. Disables automatic Go toolchain switching and user workspace selection and uses read-only module mode for the build.
- Checks native process exit codes and verifies that `go.mod` and `go.sum` have not changed before publishing the local distribution. A changed manifest is reported as an error; changes are not automatically reverted.
- Supports `-NoInstall` to prevent downloading or installing missing build tools, including UPX. Compatible executable tools must already exist, either installed or extracted in the cache. This does not prevent normal Git clone/update operations or Go module network access.

### Optional command-line parameters

| Parameter&emsp;&emsp;&emsp;&emsp;&emsp;&emsp; | Description |
| --- | --- |
| `-RepoDir <path>` | Build an existing Picocrypt NG checkout. |
| `-DistDir <path>` | External timestamped output parent. Standalone default is `Picocrypt-NG-build` beside the source. Existing checkout default is `src/` inside the source. The installer goes to `dist/windows/`. |
| `-BaseDir <path>` | Reusable toolchain/cache directory. Defaults to `Picocrypt-NG-toolchain` beside the source. |
| `-Targets <name>` | GUI, CLI, Both or All. Omit for interactive selection. `-Target` is an alias. |
| `-UpdateSource` | Fast-forward the clean official standalone checkout. |
| `-NoInstall` | Disable downloading or installing missing build tools; not an offline guarantee. |
| `-Compress` | Compress GUI and/or CLI executables using the upstream-pinned UPX version. |
| `-AssumeYes` | Skip confirmation; requires explicit `-Targets` or `-Target`. |
| `-NoPause` | Skip the final pause. |

## Requirements

- 64-bit Windows 10 or Windows 11 on x64, with Windows PowerShell 5.1. The selected upstream Go and toolchain versions must support the host OS.
- A writable source, toolchain and output location. Short local paths are recommended. The resource compiler receives individual GCC options so a directory such as `C:\Nueva carpeta` does not split the compiler command. The script selects the verified MinGW directory first on the process PATH for windres and CGO.
- Internet access for the initial source checkout, missing tools and uncached Go modules.
- Sufficient free disk space for Go, MinGW-w64, cached archives, modules and build artifacts.

Git, Go, MinGW-w64 and NSIS do not need to be manually installed beforehand on a supported environment. No separate installation of PowerShell 7, LLVM, Python or Visual Studio is required by this local build configuration. The bootstrapper compiles the upstream resource files directly rather than running the CI-only GUI wrapper, which also requires LLVM for additional PE resource validation.

## Usage

### Windows output folders

Each new run under `-build` uses local time, for example `2026∕12∕13 00∶59∶43`. The division slash (U+2215) and ratio sign (U+2236) are part of a single folder name. If that name already exists, the next run uses `2026∕12∕13 00∶59∶43 (2)`. Earlier builds stay intact.

Inside a Picocrypt NG checkout, executables still go to `src/` and the installer to `dist/windows/`. Reports and backups use the same date format under `Picocrypt-NG-build/`.

### Portable dependencies

The first MinGit download uses the latest stable x64 ZIP and verifies its SHA-256 using the official GitHub release or Scoop Main metadata. Later runs use the local executable without a release lookup. `-NoInstall` allows existing tools only. Portable acquisition does not require WinGet.

### Windows path length

New cache names for WinLibs and MinGit archives use 16 hexadecimal digits of the digest. The bootstrapper checks the full digest and can reuse existing files with longer names.

The compiler and module caches remain under the selected toolchain directory.

Paths may contain spaces. If compiler or ZIP paths are too long, choose a short `-BaseDir` such as `C:\PCTools`. Existing kits stay in place. Temporary folders use compact identifiers. Checked paths must stay below 260 characters for files and 248 for directories. External tools can create additional files.

Before building the application, the script compiles a C file including the Windows and CRT headers and asks Go to build `runtime/cgo`. These checks run at the final compiler location. Existing compatible kits remain usable. New WinLibs directories use the first 16 digits of the verified SHA-256 digest to shorten GCC paths. If an old kit fails, the resolver checks official release metadata and reuses a matching cached ZIP after verifying its full SHA-256. It leaves the original directory intact. If a compact kit still fails, inspect the compiler messages and try a shorter cache path with `-BaseDir C:\PCTools`.

### Checkout output and build targets

Existing checkouts receive selected binaries in `src/`. The `All` target also publishes the NSIS installer in `dist/windows/`.

Standalone builds and explicit `-DistDir` overrides keep their timestamped directories. In an existing checkout, the script stages packages outside the source and stores `build-info.txt` and any displaced artifacts in the sibling `Picocrypt-NG-build/2026∕12∕13 00∶59∶43/` directory. Backups are under `previous/`. The configuration shows the history root. Failed publication attempts to restore the previous files. Older reports and backups are left untouched.

The `All` target is case-insensitive. Byte counts and release totals follow the regional number format.

### Option 1 — Run the standalone script (recommended)

**Full repository** — Clone or extract this repository to a writable directory, such as `C:\Picocrypt-NG-Build-Bootstrapper`. Open a 64-bit Windows PowerShell console in the repository root and run

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\src\picocrypt_ng_build_bootstrapper.ps1"
```

**Single file** — Download [`picocrypt_ng_build_bootstrapper.ps1`](https://raw.githubusercontent.com/ElektroStudios/Picocrypt-NG-Build-Bootstrapper/main/src/picocrypt_ng_build_bootstrapper.ps1) and run this command from the folder containing the file

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\picocrypt_ng_build_bootstrapper.ps1"
```

The examples below use the repository layout. For a separate download, omit `src\` from the script path. In standalone mode the script uses its own directory as the base for default paths, regardless of the current working directory. In a full clone or ZIP this is `src/`.

Select the desired target (option `4` builds all three executables), review the configuration and select Y to proceed. The script will obtain the official source and missing compilation dependencies, then compile and package Picocrypt NG.

The resulting directory structure will be similar to:

```text
Picocrypt-NG-Build-Bootstrapper/src/
├── picocrypt_ng_build_bootstrapper.ps1
├── Picocrypt-NG/
│   ├── .git/
│   ├── src/
│   ├── dist/
│   └── VERSION
├── Picocrypt-NG-toolchain/
│   ├── Go-<version>/ (if downloaded)
│   ├── MinGW-<16 hex digits>/ (if downloaded)
│   ├── NSIS-<version>/ (if downloaded)
│   ├── UPX-<version>/ (if downloaded)
│   ├── downloads/
│   ├── go-cache/
│   └── go-mod-cache/
└── Picocrypt-NG-build/
    └── 2026∕12∕13 00∶59∶43/
        ├── Picocrypt-NG-portable.exe
        ├── Picocrypt-NG-cli.exe
        ├── Picocrypt-NG-Setup.exe
        └── build-info.txt
```

The example shows the output of the `All` target. Toolchain directories appear only if the corresponding tools are downloaded; UPX is optional.

### Build a newer revision later

By default, the script reuses the existing standalone checkout. To obtain newer official commits, run:

```powershell
.\src\picocrypt_ng_build_bootstrapper.ps1 -UpdateSource
```

This update is fast-forward-only and requires a clean checkout on the official `main` branch. Divergent history and local changes are not discarded.

### Option 2 — Build an existing Picocrypt NG checkout

Place the script in the root of your existing Picocrypt NG checkout, or specify the source path explicitly from PowerShell:

```powershell
.\src\picocrypt_ng_build_bootstrapper.ps1 -RepoDir 'D:\Projects\Picocrypt-NG'
```

The existing source is built as-is, without cloning, fetching, pulling or switching branches. The default cache remains beside the selected checkout.

### Unattended build

```powershell
.\src\picocrypt_ng_build_bootstrapper.ps1 -Targets All -AssumeYes -NoPause
```

### Portable GUI with an existing toolchain

```powershell
.\src\picocrypt_ng_build_bootstrapper.ps1 -Targets GUI -NoInstall
```

### Both executables without an installer

```powershell
.\src\picocrypt_ng_build_bootstrapper.ps1 -Targets Both
```

### Build with optional UPX compression

```powershell
.\src\picocrypt_ng_build_bootstrapper.ps1 -Targets All -Compress
```

### Custom toolchain and output directories

```powershell
.\src\picocrypt_ng_build_bootstrapper.ps1 -BaseDir 'D:\BuildTools\PicocryptNG' -DistDir 'D:\Builds\PicocryptNG'
```

### NSIS download troubleshooting

When no matching compiler is available, the bootstrapper checks the cached ZIP before downloading the portable archive specified by upstream. The bootstrapper identifies itself to SourceForge. If the upstream URL returns HTTP 403 or HTML, it tries the project download page and alternate HTTPS mirrors for the same file. With `curl.exe`, the script reports HTTP status, content type and byte count. The final PowerShell fallback accepts direct SourceForge responses only. A ZIP with an incorrect checksum is rejected immediately. If automatic provisioning fails, place the upstream checksum-matching ZIP in the toolchain's `downloads/` directory and rerun normally.

## AI Agent Support

This repository includes project-specific instructions and skills for AI-assisted development, code review, maintenance, documentation and testing.

- [`AGENTS.md`](AGENTS.md): shared engineering instructions and mandatory project skill for Codex and compatible agents.
- [`CLAUDE.md`](CLAUDE.md): Claude Code entry point for the same shared instructions.
- [`.agents/skills/picocrypt-ng-build-bootstrapper/`](.agents/skills/picocrypt-ng-build-bootstrapper/): project skill and technical references for Codex and compatible agents.
- [`.claude/skills/picocrypt-ng-build-bootstrapper/`](.claude/skills/picocrypt-ng-build-bootstrapper/): synchronized equivalent skill for Claude Code.

The guidance covers Windows PowerShell compatibility, source acquisition, dynamic Go SDK and MinGW-w64 toolchain resolution, GCC and Binutils compatibility, locked Go module dependencies, Windows resource compilation, optional UPX compression, NSIS installer packaging, cache and download integrity, build and deployment, regression verification, and release preparation.

Future toolchain design requirements are distinguished from implemented features. Both skill copies must be kept synchronized.

These files are for contributors and AI agents only. They are not required to run the standalone build script and do not introduce additional runtime dependencies.

## Testing & Known Limitations

- **Architecture:** Targets x64 only. The separate Windows 7/8 legacy CLI build and other platforms are outside the current scope.
- **Upstream changes:** Only the supported literal version declarations and current build layout are recognized. Changes to CI syntax, build tags, resources or installer inputs require review. The script does not invoke CI signing, publication or attestation workflows.
- **Toolchain integrity:** SHA-256 checks compare downloads with published metadata over HTTPS; they do not independently verify publisher signatures. Existing compatible tools and extracted caches are trusted and probed, not fully rehashed on every run. Cached archives with incorrect checksums are not silently replaced.
- **WinLibs discovery:** Requires the GitHub Releases API and a published SHA-256 asset digest when a compiler needs to be downloaded. More than one candidate may be needed if the release metadata is incomplete or actual compiler probes disagree.
- **Packaging:** Outputs are locally built and unsigned, not official signed or attested releases. An interrupted or forcibly terminated installer build may leave temporary source artifacts or backups; inspect the retained `.nsis-backup-*` directories before removing them.
- **Validation:** Tested on Windows x64, covering dependency provisioning, GUI and CLI compilation, and NSIS installer generation. The bootstrapper verifies GUI version metadata, expected output files and basic executable headers (MZ), and records SHA-256 checksums in `build-info.txt`. Unlike upstream CI, the bootstrapper does not use LLVM `llvm-readobj` to check every PE resource type or automatically run the upstream Go test suite.
- **Network access:** `-NoInstall` is not an offline guarantee. Normal Go module downloads and Git source acquisition may still need the network.
- **Windows support:** Stripped-down Windows or Windows Server Core installations may not support the GUI.

Further testing and contributions are welcome.

## Disclaimer

This is an independent community tool created to provide an optional, convenient way to build Picocrypt NG locally. It is not officially affiliated with, endorsed by, or maintained by the Picocrypt NG project. Picocrypt NG and its third-party dependencies remain the property of their respective authors and are subject to their own licenses.

The script is provided as-is. Review it and the source revision before running it, particularly when allowing automatic software installation. Locally built encryption software should be tested before relying on it for important data. Any redistribution of compiled Picocrypt NG binaries must comply with the applicable upstream and third-party license terms.

## License

This project is licensed under the **MIT License** (`MIT`). See the [LICENSE](LICENSE) file for details.

