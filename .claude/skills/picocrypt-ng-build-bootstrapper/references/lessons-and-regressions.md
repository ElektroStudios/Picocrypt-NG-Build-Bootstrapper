# Lessons and regressions

Preserve working behavior from the supplied prototype and distinguish observed defects from proposed preventive measures.

- **Menu:** the original default All on Enter and option 5 for Exit were explicitly rejected by the maintainer. Never reintroduce an implicit default, including through `-AssumeYes` without an explicit target. Use 0 to exit immediately, reprompt on invalid input, and keep aligned summaries and console spacing consistent with the sibling bootstrappers.
- **Inherited skills:** the supplied prototype carried unrelated OpenHashTab instructions. Keep the project skill name and references specific to Picocrypt NG; do not import MSI/MSVC/Qt/npm build assumptions.
- **WinLibs:** GCC version alone is insufficient to identify the required Binutils version. Release notes can reject known mismatches; actual windres output must still be checked. GNU and WinLibs vendor labels differ; allow the known parenthesized labels without weakening numeric matching. Multi-component Binutils versions must not be truncated.
- **NSIS:** preserve the prototype's recovery path for SourceForge download failures, including diagnostics, exact-version local compiler discovery and verified portable ZIP provisioning without WinGet. An HTML response or invalid ZIP header is not a successful download. Stop on a true ZIP hash mismatch. Always use an absolute installer script path to avoid doubled resource paths.
- **Drive root:** preserve the root separator for `C:\` and do not recreate an existing drive root with `New-Item`. Short, local paths are recommended.
- **Resources and installer backups:** never silently replace a pre-existing `.syso`; preserve source binaries and retain recovery backups if restoration fails. Do not launch the installer during compilation.
- **Console:** preserve temporary UTF-8 output and restore the original code page; do not introduce redundant warnings about publishing or irrelevant status lines.
- **Caches and NoInstall:** reuse compatible tools, do not overwrite cached archives with bad hashes, and do not install UPX when compression is not requested. NoInstall is not an offline promise.

The original prototype was reported working in a Windows VM by the maintainer. Do not claim that later revisions were compiled or functionally verified on Windows unless there is actual test evidence for those revisions.

## Windows path regression checks

Use a digest prefix for WinLibs ZIP names and validate the full SHA-256. Reuse accessible legacy archives after verification. Check SDK entries before extraction and shorten temporary compiler and packaging paths. Paths may contain spaces. If compiler or ZIP paths are too long, choose a short `-BaseDir` such as `C:\PCTools`. Existing kits stay in place. Exercise `tests/Test-Layout.ps1` at the 259/260 file and 247/248 directory boundaries. Keep staging under the selected parent and use a 12-digit random hexadecimal suffix with collision checks.

Run `tests/Test-Extraction.ps1` and reject excessive paths before writing any entry. Never retry a path violation with `Expand-Archive`.

## SourceForge HTTP 403

The generic Mozilla/5.0 user agent produced HTTP 403 for the NSIS ZIP. Keep the project identifier for curl and Invoke-WebRequest. Preserve the upstream version and URL encoding across mirror attempts. Run `tests/Test-NSIS.ps1` to check partial file cleanup, HTTP and HTML recovery, cache reuse and immediate rejection of an incorrect ZIP digest.

## Compact paths and cache reuse

New cache names for WinLibs and MinGit archives use 16 hexadecimal digits of the digest. The bootstrapper checks the full digest and can reuse existing files with longer names. Run `tests/Test-Layout.ps1` for legacy cache reuse and path limits. The compiler and module caches remain under the selected toolchain directory.
