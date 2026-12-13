<p align="center">
  <a href="https://github.com/Picocrypt-NG/Picocrypt-NG">
    <img src="images/banner.png" alt="Picocrypt NG" />
  </a>
</p>

# Picocrypt NG Build Bootstrapper

## Overview

This repository provides [`src/picocrypt_ng_build_bootstrapper.ps1`](src/picocrypt_ng_build_bootstrapper.ps1), a standalone, interactive PowerShell script designed to automate the entire [Picocrypt NG](https://github.com/Picocrypt-NG/Picocrypt-NG) build process for 64-bit Windows, from obtaining the source code, preparing the build environment and installing missing dependencies to compiling the GUI and CLI applications and generating the corresponding NSIS installer.

## Motivation

I wanted to build Picocrypt NG from the latest commits without having to wait for another official release or remember the environment setup and packaging commands every time.

Rather than manually setting up Go, resolving compiler and packaging dependencies and running the individual build commands, I developed this script to automate the entire process and keep previous builds separate from the source checkout.

My goal is a convenient and repeatable build experience: select the desired distribution, let the script handle the necessary setup and compilation, and obtain the resulting executables without manually installing the build tools.

See also my other [Build Bootstrapper projects](https://github.com/ElektroStudios?tab=repositories&q=Bootstrapper&type=public&sort=name) for a similar approach to Windows build automation.

## Screenshots

_These screenshots may show an earlier version of the script._

<p align="center">
  <img src="./images/screenshot_01.png" width="48%" alt="01" />
  <img src="./images/screenshot_02.png" width="48%" alt="02" />
</p>

<p align="center">
  <img src="./images/screenshot_03.png" width="48%" alt="03" />
  <img src="./images/screenshot_04.png" width="48%" alt="04" />
</p>

## Build targets

| # | Target | Output |
|---|---|---|
| 1 | `GUI` | `Picocrypt-NG-portable.exe` |
| 2 | `CLI` | `Picocrypt-NG-cli.exe` |
| 3 | `Both` | GUI and CLI executables |
| 4 | `Installer` | `Picocrypt-NG-Setup.exe` only |
| 5 | `All` | Both executables and `Picocrypt-NG-Setup.exe` |

## Requirements

- **System:** Windows 10 or 11 (x64) with 64-bit Windows PowerShell 5.1.
- **Workspace:** A short, writable local directory path for the source, tools and build output.
- **Network:** Internet access for the first build and any uncached dependencies.

## Automatic setup

The script obtains Git when needed and prepares the Go and MinGW-w64 versions specified by the source checkout. Only **All** and **Installer** use NSIS. The script reuses an existing compiler or tries a verified portable ZIP before installing NSIS.

The script reuses compatible tools and cached downloads. It can install WinGet automatically if a package needs it.

## Usage

### Run the standalone script

Save [picocrypt_ng_build_bootstrapper.ps1](https://raw.githubusercontent.com/ElektroStudios/Picocrypt-NG-Build-Bootstrapper/main/src/picocrypt_ng_build_bootstrapper.ps1) in a writable folder, review it and open PowerShell there. If you cloned this repository, open PowerShell in `src/`.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\picocrypt_ng_build_bootstrapper.ps1"
```

Type a menu number and press **Enter**. Review the configuration, then enter **Y** to start or **N** to cancel. Choose **0** to exit the menu.

The default build uses the official `main` branch. Pass `-RepoDir` to compile a local revision. To send all artifacts to one directory outside the checkout, also specify `-DistDir`.

| Folder beside the standalone script | Contents |
| --- | --- |
| `Picocrypt-NG/` | Reusable source checkout |
| `Picocrypt-NG-toolchain/` | Build tools and cached downloads |
| `Picocrypt-NG-build/` | A new dated folder for each successful build |

In an existing checkout, executables go to `src/` and the installer goes to `dist/windows/`. Reports and backups stay in `Picocrypt-NG-build/`.

If the NSIS download fails, save the official ZIP at the cache path shown in the error. The script checks its SHA-256 on the next run.

### Examples

Run these commands from the folder containing the script.

```powershell
# Build both executables without an installer
.\picocrypt_ng_build_bootstrapper.ps1 -Targets Both

# Build the GUI from a local checkout using existing tools
.\picocrypt_ng_build_bootstrapper.ps1 -RepoDir 'D:\Projects\Picocrypt-NG' -Targets GUI -NoInstall

# Publish only the NSIS installer
.\picocrypt_ng_build_bootstrapper.ps1 -Targets Installer

# Compress the executables with UPX and package the installer
.\picocrypt_ng_build_bootstrapper.ps1 -Targets All -Compress
```

## Command-line options

| Parameter | Description |
| --- | --- |
| `-Targets <name>` | Select `GUI`, `CLI`, `Both`, `All` or `Installer`. Omit for the menu. |
| `-RepoDir <path>` | Build an existing source checkout. |
| `-BaseDir <path>` | Choose a separate toolchain cache. |
| `-DistDir <path>` | Publish to dated folders under an external directory. |
| `-Compress` | Use UPX on the selected executables before packaging. |
| `-UpdateSource` | Update the managed source by fast-forward only. Local changes block the update. |
| `-NoInstall` | Disable automatic installation of missing prerequisites, including WinGet. |
| `-AssumeYes` | Skip the main confirmation with an explicit `-Targets`. |
| `-NoPause` | Skip the final Enter prompt. |

## Known Limitations

- **Architecture:** Targets x64 only. The separate Windows 7/8 legacy CLI build and other platforms are outside the current scope.
- **CLI dependencies:** CLI-only builds still require MinGW-w64. The bootstrapper enables CGO for every target.

## AI Agent Support

Contributors can use [AGENTS.md](AGENTS.md) or [CLAUDE.md](CLAUDE.md) for project guidance and [tests/](tests/) for regression checks. These files are optional when running the standalone script.

## Disclaimer

**The script is provided as-is. Use it at your own risk.** Review the source revision before building. Keep independent backups of important data when testing locally compiled encryption software.

This independent community project is unaffiliated with the upstream developers. Redistribution of compiled binaries is subject to the applicable upstream and third-party licenses.

## License

This project is licensed under the **MIT License** (`MIT`). See the [LICENSE](LICENSE) file for details.
