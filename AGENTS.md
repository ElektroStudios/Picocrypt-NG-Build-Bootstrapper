# Picocrypt NG Build Bootstrapper

## Mandatory project skill

Use `picocrypt-ng-build-bootstrapper` for every repository task, including implementation, review, defect investigation, testing, refactoring, documentation and release preparation.

Select exactly one local copy:
- OpenAI Codex and compatible agents: `.agents/skills/picocrypt-ng-build-bootstrapper/SKILL.md`.
- Claude Code: `.claude/skills/picocrypt-ng-build-bootstrapper/SKILL.md`.
- Other agents: use native discovery or the `.agents/skills/` copy.

If the preferred copy is unavailable, use the identical alternative. Resolve references relative to the selected skill. Report inaccessible instructions; do not claim compliance with unread material.

## Non-negotiable requirements

- Read the skill and mandatory references, then the relevant task references. Inspect the actual script, README and selected upstream checkout. Explicit user requirements take precedence over general defaults.
- Maintain a self-contained Windows PowerShell 5.1 bootstrapper for Windows x64. Preserve standalone and existing-checkout modes, explicit target selection with `0` to exit, no default selection on Enter, explicit confirmation and existing command-line contracts.
- Use the official `Picocrypt-NG/Picocrypt-NG` `main` branch. Extract requirements dynamically from the checkout being built: exact Windows CI Go pin, `go.mod` minimum and applicable toolchain directive, GCC and Binutils pins, NSIS and UPX archive metadata. Never substitute arbitrary latest versions or hardcode current pins. Fail explicitly on unsupported or conflicting declarations.
- Prefer compatible installed tools and validated reusable caches, then official or upstream-declared downloads. Verify SHA-256 before extraction or execution; probe actual executables and compiler target. Respect `-NoInstall` for every build tool including UPX. Go module and Git network access are distinct from tool provisioning.
- Preserve the upstream GUI resource inputs, CGO configuration, build tags, linker flags and NSIS layout. Do not silently substitute the legacy CLI, require LLVM without justification, modify cryptographic code or claim official signing/provenance.
- Protect source revisions, local modifications, existing files and prior builds. Scope and restore process environment and console encoding; use unique owned staging paths and per-source/cache locks. Check native exit codes, verify manifests and artifacts, and preserve backups if restoration fails.
- Write English identifiers, comments, console messages and documentation. Keep console headings and spacing consistent with the sibling bootstrappers. Avoid redundant notices and misleading success messages.
- Keep README, AGENTS.md, CLAUDE.md and both skill trees synchronized with actual behavior. Do not claim tests passed unless executed. Deliver changes as ZIP files and provide English commit suggestions; do not create commits, branches, tags or releases on behalf of the maintainer.

## Repository layout

Maintain the standalone entry point at `src/picocrypt_ng_build_bootstrapper.ps1`. Keep `tests/` at the root and run the PowerShell tests from there. Resolve standalone defaults beside the script, including when it lives in `src/`. Keep existing checkout behavior and explicit overrides.
