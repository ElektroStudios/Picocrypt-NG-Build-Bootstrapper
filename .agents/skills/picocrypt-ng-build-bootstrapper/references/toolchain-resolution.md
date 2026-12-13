# Toolchain resolution

## Requirement sources and version semantics

| Requirement | Selected upstream source | Contract |
| --- | --- | --- |
| Application version | `VERSION` | Literal supported numeric version |
| Go minimum | `src/go.mod`, `go` directive | Minimum, not necessarily an exact pin |
| Go build version | `.github/actions/build-windows/action.yml`, `go-version` | Exact stable numeric CI version; must satisfy module minimum and supported toolchain directive |
| GCC | `.github/scripts/build-windows-gui.ps1`, comparison against `$gccVersion` | Exact upstream pin |
| Binutils | Same script, `$binutilsVersion` | Exact upstream pin, probed via windres |
| NSIS | `.github/scripts/install-nsis.ps1` | Exact version from portable ZIP URL and upstream expected SHA-256 |
| UPX | `.github/actions/build-windows/action.yml` | Exact version from Windows x64 ZIP URL and `UPX_SHA256` |

Do not hardcode the current numeric pins. Require unique supported declarations. Parse as data; do not execute remote YAML or upstream installation scripts merely to extract versions. If an upstream expression, toolchain directive, dependency layout or required version is unsupported, fail with the relevant path and reason. Do not extrapolate requirements from latest available packages. If introducing more general parsers, cover multiple declarations, quoted/unquoted values, comments, line endings and conflicting versions in tests.

## Resolution order

1. Prefer working installed tools on PATH and supported conventional locations. Probe actual executable output; do not trust directory names, registry values or package manager success alone. Search all matching PATH entries where supported.
2. Reuse compatible extracted caches without redownloading. Cache names are derived from tool identity/version (and WinLibs archive identity/digest), never today's version numbers. Keep existing directory naming compatible where possible so users do not have to download working tools again.
3. Only when installation is permitted, reuse verified downloaded archives or retrieve missing tools. Respect `-NoInstall` in every route including Git, Go, MinGW, NSIS and UPX. Current `-NoInstall` requires extracted tools, not just cached archives. `go mod download`/Git operations are not covered by this restriction.

## Go

Use the exact supported CI Go version validated against `go.mod` and the optional `toolchain` directive. Match `go version` to Windows amd64 and the selected version. Disable auto toolchain switching (`GOTOOLCHAIN=local`) and inherited GOROOT during discovery. Use `go.dev/dl/?mode=json&include=all` to find the unique Windows amd64 archive and SHA-256; verify before extraction. Re-probe the actual version. Use `Go-<version>/go/bin/go.exe` cache layout. Preserve cached archives and fail on hash mismatch. Use selected `GOROOT`, dedicated GOCACHE and GOMODCACHE; do not globally install Go or change user Go settings.

## MinGW-w64 / GCC / Binutils

Both GUI and CLI currently use CGO and a Windows x64 GCC toolchain. Inspect actual upstream flags before changing this. Validate `gcc -dumpfullversion`, `gcc -dumpmachine` (x86_64 Windows MinGW target), and `windres --version` for the required Binutils version. Support known GNU/WinLibs vendor descriptions in the windres banner, including multi-component numeric versions. Do not relax exact matching or infer Binutils solely from GCC. Preserve the toolchain directory on PATH while probing and building.

When a compatible compiler is absent, paginate the official WinLibs GitHub releases API. Consider stable x86_64 POSIX/SEH/UCRT ZIP variants matching the exact GCC version. Skip draft/prerelease releases, untrusted download URLs and missing/malformed asset SHA-256 digests. If a release's notes contain one unambiguous GNU Binutils declaration that differs from the required version, reject that candidate without downloading. Missing/ambiguous notes are not evidence of incompatibility: verify the actual compiler after extraction. Require the GitHub asset `digest` (`sha256:<64 hex digits>`), verify the complete archive and extract into an owned staging directory. Probe GCC/target/windres before moving a new kit into its final reusable cache. Keep the extracted cache name compact (MinGW- plus 16 hex digits of SHA-256). Verify the full official digest for ZIP reuse. Validate the final path with an actual CRT/Windows header compile and go build runtime/cgo. Check existing installations with the same probes. Preserve unusable older caches and do not silently move them. Do not repeatedly download large incompatible candidates or silently replace a mismatched existing kit. Existing candidate ZIPs may remain cached for future requirements.

## NSIS and UPX

NSIS is needed only for `All` and `Installer`. Prefer a matching installed `makensis.exe` (PATH, known directories or NSIS registry), then extracted cache. Resolve exact version, URL and hash from upstream. If no matching compiler exists, verify a cached ZIP or download the upstream portable archive. Install the pinned NSIS version only after portable sources are unavailable. A locally installed NSIS is version-probed; the direct ZIP route uses the upstream SHA-256. Use the shared downloader for SourceForge. Keep HTTPS-only curl redirects, curl status/type/size diagnostics and the ZIP header check. The final web fallback disables redirects for this archive. Never accept HTML as ZIP or retry a genuine checksum mismatch. Cached archive validation precedes extraction and the extracted compiler is re-probed.

UPX is opt-in via `-Compress`. Never introduce it as a mandatory dependency. Extract its exact version and SHA-256 from the current upstream Windows action. Prefer installed or extracted matching versions; verify the upstream x64 archive otherwise. Respect `-NoInstall` before downloading or extracting new tools. Do not apply compression to unselected outputs or the installer itself. Do not confuse optional local compression with reproducing official signed release bytes.

## Portable tools and future changes

Use portable MinGit when needed. Allow only the exact NSIS version via WinGet after portable mirrors fail. Future tool downloads must have trustworthy published hashes (GitHub asset digest where applicable), validated real versions and dynamically derived cache identities. Do not import Qt, aqtinstall, npm, Visual Studio, WiX, LLVM or other sibling-project dependencies as mandatory tools without upstream evidence. LLVM is currently used only by upstream CI for additional resource validation, not by this local script.

## Portable dependency regression checks

Reuse an existing Git executable or a validated MinGit cache. Download the official Git for Windows x64 MinGit ZIP only when needed. Require the full release or Scoop Main SHA-256 before extraction and restore the process PATH on exit. Prefer portable NSIS. Preserve the exact version on WinGet fallback. Run `tests/Test-PortableGit.ps1` offline.
