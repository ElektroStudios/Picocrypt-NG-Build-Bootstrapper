# Repository and contracts

## Scope

This repository maintains one self-contained `picocrypt_ng_build_bootstrapper.ps1`, not Picocrypt NG itself. The official upstream is `https://github.com/Picocrypt-NG/Picocrypt-NG.git`, branch `main`. The local bootstrapper targets x64 Windows 10/11 with Windows PowerShell 5.1. Do not import platform assumptions or requirements from unrelated bootstrappers. The separate legacy Windows CLI, signing/attestation workflows and other platforms are outside scope.

## Target and parameter contracts

| Menu | `-Targets` value | Output |
| --- | --- | --- |
| 1 | GUI | Picocrypt-NG-portable.exe |
| 2 | CLI | Picocrypt-NG-cli.exe |
| 3 | Both | GUI and CLI |
| 4 | All | GUI, CLI and Picocrypt-NG-Setup.exe |
| 0 | None | Exit immediately |

Never select a target on Enter, invalid input or omission of a parameter. Prompt again on invalid input. No default target. `-Target` is an alias for `-Targets`; preserve existing callers. `-AssumeYes` requires an explicit target, and skips the confirmation only. `-NoPause` suppresses the final pause. Exit/cancellation must return zero and must not clone, install or build. Failure returns nonzero. Require a console for interactive prompts.

`-RepoDir` selects an existing checkout; `-BaseDir` and `-DistDir` override the cache and output parent; `-UpdateSource` applies only to standalone mode. `-Compress` opts in to UPX, otherwise no compression. `-NoInstall` prohibits downloading/installing missing build tools, including UPX; already extracted compatible tools are required. It does not imply offline Go modules or Git operations.

## Layout

```text
Picocrypt-NG-Build-Bootstrapper/
├── picocrypt_ng_build_bootstrapper.ps1
├── Picocrypt-NG/
├── Picocrypt-NG-toolchain/
│   ├── Go-<version>/
│   ├── MinGW-<package>-<digest>/
│   ├── NSIS-<version>/
│   ├── UPX-<version>/
│   ├── downloads/
│   ├── go-cache/
│   └── go-mod-cache/
└── Picocrypt-NG-build/
    └── <timestamp>/
        ├── <selected executables>
        └── build-info.txt
```

Only necessary tool directories appear. Standalone cache and output paths are siblings of the source. Keep custom paths disjoint. The root `.gitignore` must exclude default standalone directories and `.picocrypt-ng-clone-*` staging directories, not unrelated project files. Use `build-info.txt` for observed artifact hashes, sizes and toolchain/source metadata; it is not an official release manifest.

## Output, dependencies and verification

Publish selected binaries and build-info.txt to src in existing checkouts. Place the NSIS installer in dist/windows when building All.

Standalone builds and explicit `-DistDir` overrides keep their timestamped directories. In an existing checkout, the script backs up conflicting output names under `.previous-<id>` in each destination and attempts to restore them if publication fails. Unrelated files stay in place.

Handle the All target consistently regardless of capitalization. Group byte counts and release totals using the current culture.

Use regional grouping for displayed counts and sizes. Keep versions, checksums, identifiers and machine inputs literal. Run the offline scripts in `tests/` individually with `-NoProfile` (`Test-Downloads.ps1`, `Test-Extraction.ps1`, `Test-Menu.ps1`, `Test-Output.ps1`, `Test-Requirements.ps1`).
