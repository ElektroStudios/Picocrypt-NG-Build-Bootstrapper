# Safety and integrity

## Trust and downloads

Only use official Go release metadata and HTTPS archive URLs, WinLibs release assets from `brechtsanders/winlibs_mingw`, upstream-declared NSIS/UPX URLs and hashes, and the official WinGet source or Microsoft WinGet recovery mechanism. Require a valid SHA-256 and compare before extraction/execution. WinGet validates its own package manifests; do not claim this is the same as verifying the upstream portable NSIS ZIP. A matching local executable version does not prove complete cache integrity. Do not disable certificate, digest or Go module verification. If a valid ZIP fails its checksum, stop rather than trying another mirror to bypass it. Non-ZIP responses or network errors can trigger documented endpoint fallback. Existing corrupt archives must be investigated, not silently deleted. Never treat artifact SHA-256 as proof of official release signing.

## Filesystem and concurrency

Keep cache and external output disjoint from source. Permit only the documented native publication paths inside the checkout. Reject directory junctions and symlinks on selected paths, including their ancestors. Use unique owned staging paths; do not overwrite existing output or user-owned tool installations. Check source and cache locks independently; current source locks are per normalized source path under the current user's local application data. Locking coordinates cooperating bootstrapper runs, not arbitrary tools or all users. Preserve recovery backups if restoration fails. Do not delete unexpected files, reparse points or directories to force a build through. Never reset Git changes. Allow temporary GUI and NSIS inputs, owned staging and validated checkout publication. Go may update module manifests, in which case output publication must fail and the user must inspect changes. Do not silently restore or overwrite edited manifests.

## Process and confidentiality

Scope and restore PATH, Go-related environment, TLS and output encoding. Use local Go toolchain selection, no user workspace, read-only module mode for builds, and dedicated Go caches. Never alter global Go configuration, disable module checksum verification or request credentials for a local build. Do not invoke release signing, upload or publishing jobs. Do not run newly generated encryption software on irreplaceable data without separate verification. Preserve upstream cryptographic and installer behavior rather than patching application code for build convenience.

## Verified ZIP extraction

Keep `Expand-ToolZip` self-contained. Verify SHA-256 first, validate paths before writing and use a fresh, owned staging directory. Use .NET extraction with local progress enabled even inside a quiet metadata request. Refresh at 500 ms intervals and on completion. Never retry cancellation, unsafe paths or failed integrity checks. For recoverable extraction errors clear only the owned stage, retry once with `Expand-Archive` and check the result. Preserve executable probes before cache reuse. Run `tests/Test-Extraction.ps1` and `tests/Test-Downloads.ps1` offline.

## Windows download transport

Use `Receive-DownloadFile` for direct HTTPS transfers. Prefer System32 `curl.exe`. Only unelevated processes may search PATH if that copy is missing. Keep `--disable` first, disable globbing, restrict curl redirects to HTTPS and pass the output leaf in its parent working directory. Keep the native meter attached to the console. Limit curl to two transient retries and detect stalls without imposing a short deadline on large files. Report nonzero exit codes without switching transports.

When curl is unavailable, try foreground BITS for public files. Poll real byte counts, bound inactivity and clean up only the owned job. Propagate cancellation. If BITS is missing or fails, remove any owned partial file before using `Invoke-WebRequest -UseBasicParsing` with local progress suppression. Keep metadata parsing separate. Never change profiles, bypass integrity checks, replace existing caches or intercept package manager downloads.

Run `tests/Test-Downloads.ps1` for offline dispatch and cancellation checks. On Windows PowerShell 5.1, also exercise real curl, BITS and web transfers, a stalled connection, Ctrl+C, corrupt files and cache reuse.

The script still checks SHA-256 before extraction. SourceForge can return HTML instead of a ZIP. The script can try another endpoint in that case, but a ZIP with an incorrect checksum stops the build.
