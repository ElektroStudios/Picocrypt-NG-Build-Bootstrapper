# Repository and contracts

## Scope

This repository maintains one self-contained `src/picocrypt_ng_build_bootstrapper.ps1`, not Picocrypt NG itself. The official upstream is `https://github.com/Picocrypt-NG/Picocrypt-NG.git`, branch `main`. The local bootstrapper targets x64 Windows 10/11 with Windows PowerShell 5.1. Do not import platform assumptions or requirements from unrelated bootstrappers. The separate legacy Windows CLI, signing/attestation workflows and other platforms are outside scope.

## Target and parameter contracts

| Menu | `-Targets` value | Output |
| --- | --- | --- |
| 1 | GUI | Picocrypt-NG-portable.exe |
| 2 | CLI | Picocrypt-NG-cli.exe |
| 3 | Both | GUI and CLI |
| 4 | Installer | Picocrypt-NG-Setup.exe only |
| 5 | All | GUI, CLI and Picocrypt-NG-Setup.exe |
| 0 | None | Exit immediately |

Never select a target on Enter, invalid input or omission of a parameter. Prompt again on invalid input. No default target. `-Target` is an alias for `-Targets`; preserve existing callers. `-AssumeYes` requires an explicit target, and skips the confirmation only. `-NoPause` suppresses the final pause. Exit/cancellation must return zero and must not clone, install or build. Failure returns nonzero. Require a console for interactive prompts.

`-RepoDir` selects an existing checkout; `-BaseDir` and `-DistDir` override the cache and output parent; `-UpdateSource` applies only to standalone mode. `-Compress` opts in to UPX, otherwise no compression. `-NoInstall` prohibits downloading/installing missing build tools, including UPX; already extracted compatible tools are required. It does not imply offline Go modules or Git operations.

## Layout

```text
Picocrypt-NG-Build-Bootstrapper/
├── src/picocrypt_ng_build_bootstrapper.ps1
├── Picocrypt-NG/
├── Picocrypt-NG-toolchain/
│   ├── Go-<version>/
│   ├── MinGW-<16 hex digits>/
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

Publish selected binaries to src in existing checkouts. Place the NSIS installer in dist/windows for All and Installer. Installer leaves no new application binaries in src.

Standalone builds and explicit `-DistDir` overrides keep their timestamped directories. In an existing checkout, the script stages packages outside the source and stores `build-info.txt` and any displaced artifacts in the sibling `Picocrypt-NG-build/2026∕12∕13 00∶59∶43/` directory. Backups are under `previous/`. The configuration shows the history root. Failed publication attempts to restore the previous files. Older reports and backups are left untouched.

Handle All and Installer consistently regardless of capitalization. Group byte counts and release totals using the current culture.

Use regional grouping for displayed counts and sizes. Keep versions, checksums, identifiers and machine inputs literal. Run the offline scripts in `tests/` individually with `-NoProfile` (`Test-Downloads.ps1`, `Test-Extraction.ps1`, `Test-Menu.ps1`, `Test-Output.ps1`, `Test-Requirements.ps1`).

## Git working tree

Keep bootstrapper reports, backups and private packaging stages outside the upstream checkout. Never edit upstream Git ignore rules, index or tracked files to hide generated artifacts. Compare Git status before and after a repeated build, including untracked files. Preserve pre-existing changes and recovery files. Keep GUI and CLI executables in src and the NSIS installer in dist/windows. Save reports and displaced artifacts in the sibling Picocrypt-NG-build directory. Verify Git status, collisions and rollback in an isolated checkout. Run `tests/Test-GitStatus.ps1` with Git available.

## Repository layout

Keep `src/picocrypt_ng_build_bootstrapper.ps1` self-contained and keep `tests/` at the repository root. Update README links, test paths and `.sonarcloud.properties` together. Run `tests/Test-Layout.ps1` after layout changes. Anchor standalone paths to the script directory even inside `src/`. Never use the presence of tests or a README to select the parent directory. Preserve explicit overrides and upstream checkout behavior. Preserve the release asset filename.
