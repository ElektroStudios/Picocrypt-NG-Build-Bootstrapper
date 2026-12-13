# Testing and verification

Separate static review from actual runtime tests. Use PowerShell's AST parser in a Windows PowerShell 5.1 environment if available. A successful parse does not validate Windows process execution. Test actual native exit codes, failed download/probe behavior, filesystem restoration and outputs on a disposable Windows VM. Never report tests as passed unless executed.

## Minimum regression matrix

| Area | Cases |
| --- | --- |
| Menu | 1–5 map correctly; 0 exits without provisioning; Enter/invalid keys reprompt; Y/N confirmation; explicit target with AssumeYes; missing target with AssumeYes rejected; no pause on cancellation |
| Paths | Drive root, spaces, relative RepoDir, custom BaseDir/DistDir, non-nested paths, junction rejection, missing source and partial source |
| Git | First clone; offline reuse with Git; wrong origin/branch; dirty reuse; dirty update rejection; fast-forward; local-ahead/divergent update rejection; existing checkout unchanged |
| Requirement parser | Current upstream files; synthetic changed pins; minimum vs exact Go; unsupported directives; missing/duplicate/conflicting declarations; CRLF and LF |
| Tool discovery | Compatible installed and extracted cache; multiple PATH entries; wrong arch/version; missing tool with NoInstall; cached ZIP with wrong SHA-256; actual version mismatch |
| WinLibs | Pagination; known Binutils mismatch skipped before download; missing/ambiguous notes still probed; malformed/missing digest; wrong target; GNU/WinLibs banner; staged validation before cache move |
| NSIS | Existing compatible NSIS; WinGet only after mirror exhaustion; cached ZIP; SourceForge HTTP/non-ZIP fallback; checksum mismatch fatal; invalid existing cache; NoInstall |
| UPX | Absent by default; installed/cache reuse; exact version/digest; NoInstall with missing UPX; failed compression |
| Build | All five modes; GUI metadata/resources; CLI without GUI object; module reuse; changed module files; build failures; expected outputs and headers |
| Isolation | Concurrent runs with same cache or same source; environment/code page restored; prior distributions untouched; pre-existing NSIS binaries restored on success/failure; recovery backup retained on failed restore |

## Real Windows verification

Use both clean Windows 10 x64 and a normal Windows 11/developer installation if available. Test actual output GUI launch, CLI help and benign disposable-file encryption/decryption round trip, and install/uninstall behavior in a disposable VM. Check compatibility/interoperability with upstream and correct Windows version resources. Do not test with irreplaceable data. Upstream CI runs additional native tests, PE resource validation and signing flows that this script does not reproduce. If no Windows test environment is available, state which static/fixture checks were performed and provide the ZIP without claiming end-to-end validation.

## Compiler paths containing spaces

Run tests/Test-Windres.ps1 offline. On Windows PowerShell 5.1, test All with spaces in the source, compiler and output paths. Validate the real Windows resource version, CLI and NSIS installer and check PATH and CC restoration.

Run tests/Test-Compiler.ps1. Check failures with missing nested headers and failed runtime/cgo, cleanup and restoration, old and compact caches, and verified archive reuse without downloading another ZIP.

Run `tests/Test-NSIS.ps1` offline to exercise the portable compiler acquisition path.

Run `tests/Test-InstallerTarget.ps1` for option 5, mixed-case target names, optional compression, external and in-tree publication, failed packaging and source restoration.
