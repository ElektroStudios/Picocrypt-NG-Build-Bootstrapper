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
