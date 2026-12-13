---
name: picocrypt-ng-build-bootstrapper
description: Maintain and review the standalone Picocrypt NG Windows PowerShell 5.1 build bootstrapper, including dynamic upstream requirement extraction, Git source acquisition, Go and WinLibs provisioning, Windows GUI resources, CLI, NSIS packaging, optional UPX compression, integrity, testing and documentation.
---
# Picocrypt NG Build Bootstrapper engineering protocol

Use this skill for every repository task. Read all mandatory references in full and consult the relevant task references. The actual checkout and explicit user requirements override stale descriptive baselines. Do not present proposed improvements as implemented behavior.

## Mandatory references (all tasks)

- [Repository and contracts](references/repository-and-contracts.md): scope, build targets, inputs and outputs.
- [Coding standards](references/coding-standards.md): Windows PowerShell 5.1, defensive programming and console conventions.
- [Safety and integrity](references/safety-and-integrity.md): filesystem ownership, trust and process isolation.

## Task-specific references

- [Source acquisition](references/source-acquisition.md): standalone cloning and existing checkout policy.
- [Toolchain resolution](references/toolchain-resolution.md): Go, GCC, Binutils, WinLibs, NSIS, UPX and cache selection.
- [Build and deployment](references/build-and-deployment.md): CGO, resource compilation, installer inputs and artifact validation.
- [Testing and verification](references/testing-and-verification.md): test matrix, negative paths and Windows validation.
- [Lessons and regressions](references/lessons-and-regressions.md): preserve observed fixes and avoid known failure classes.
- [Delivery and release](references/delivery-and-release.md): documentation, synchronized skills, ZIP delivery and release conventions.

## Workflow

1. Inspect the actual script, documentation and the selected upstream revision. Identify supported formats and build requirements before editing.
2. Define scope, allowed side effects, compatibility requirements and failure/cancellation semantics. Preserve both source modes and explicit target selection.
3. Extract requirements as data from upstream, distinguishing minimum versions from exact pins. Prefer installed compatible tools, then verified caches, then official or upstream-declared downloads.
4. Review the build pipeline as a whole: Go environment, CGO, resource compilation, GUI and CLI flags, compression, NSIS inputs, restoration and output validation. Never weaken a failed integrity or compatibility check to make a build appear successful.
5. Test relevant success and failure cases, including real Windows builds when available. Clearly distinguish static checks, mocked tests, successful Windows builds and functional application/installer testing.
6. Update README and both skill copies where necessary. Deliver changed/new files as a ZIP; do not modify Git history or remote state on the maintainer's behalf.

## Dependency recovery

Public file transfers can switch from `curl.exe` to foreground BITS and then `Invoke-WebRequest` on recoverable network or HTTP errors. Cancellation and failed integrity checks do not authorize installation.

Reuse working Git or cached MinGit first. If the GitHub API is unavailable, read MinGit metadata from Scoop Main and verify the official GitHub archive. If portable acquisition is unavailable, install Git for Windows via WinGet.

Only All and Installer need NSIS. If all portable mirrors are unavailable, request the exact upstream version from WinGet and verify the compiler.

When a package requires WinGet, the script checks the client, tries to register App Installer, then uses `Microsoft.WinGet.Client` to install or repair WinGet and verifies it again. This may install the NuGet provider and the module from PowerShell Gallery for the current user. `-NoInstall` blocks these changes. Windows policies or missing AppX components can prevent setup.

Run `tests/Test-Fallbacks.ps1` offline and test setup on a disposable Windows VM.

## Windows menus and publication

Check target-independent workspace paths before the menu. Use `Read-BuildSelection` and `Read-MenuChoice` for line input with Enter, no default, `[0] Exit` and a blank line after each response. Keep configuration labels aligned. Format displayed counts with regional N0 and fractional measurements with N1. Preserve exact versions, hashes, native tool output and machine input.

Use `Get-BuildOutputPath` for Windows publication folders. The invariant local format is `yyyy∕MM∕dd HH∶mm∶ss` with U+2215 and U+2236. Use the first free name, adding ` (2)` only on collision, then ` (3)` and so on. Never overwrite previous results or include build options, random IDs or milliseconds in the folder name. Keep private staging names unique. Run `tests/Test-Consistency.ps1` and the project-specific publication tests.

Use the same timestamp for checkout history. Preserve the upstream GUI, CLI and installer destinations in an existing checkout.


## Cross-project consistency

Keep each script self-contained. Run `tests/Test-Consistency.ps1` locally and add `-CompareSiblings` when all six projects share a parent. Update matching functions and their callers together. Use `.staging-` for publication, `.work-` for source snapshots, `.kit-` for extracted tools and `.dl-*.part` for transfers. Keep temporary names private. Clean up only owned paths and never follow directory links.
Lock the toolchain and source before modifying them. Validate a new checkout under `.clone-` before moving it into place. Only update a clean checkout by fast-forward.
