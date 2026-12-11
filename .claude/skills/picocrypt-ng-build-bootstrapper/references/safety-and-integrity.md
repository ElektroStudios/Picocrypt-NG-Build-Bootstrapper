# Safety and integrity

## Trust and downloads

Only use official Go release metadata and HTTPS archive URLs, WinLibs release assets from `brechtsanders/winlibs_mingw`, upstream-declared NSIS/UPX URLs and hashes, and the official WinGet source or Microsoft WinGet recovery mechanism. Require a valid SHA-256 and compare before extraction/execution. WinGet validates its own package manifests; do not claim this is the same as verifying the upstream portable NSIS ZIP. A matching local executable version does not prove complete cache integrity. Do not disable certificate, digest or Go module verification. If a valid ZIP fails its checksum, stop rather than trying another mirror to bypass it. Non-ZIP responses or network errors can trigger documented endpoint fallback. Existing corrupt archives must be investigated, not silently deleted. Never treat artifact SHA-256 as proof of official release signing.

## Filesystem and concurrency

Use separate, non-nested source/cache/output paths. Reject directory junctions and symlinks on selected paths, including their ancestors. Use unique owned staging paths; do not overwrite existing output or user-owned tool installations. Check source and cache locks independently; current source locks are per normalized source path under the current user's local application data. Locking coordinates cooperating bootstrapper runs, not arbitrary tools or all users. Preserve recovery backups if restoration fails. Do not delete unexpected files, reparse points or directories to force a build through. Never reset Git changes. The temporary GUI resource object and NSIS staging binaries are the only intentional source-tree writes by the bootstrapper; Go may update module manifests, in which case output publication must fail and the user must inspect changes. Do not silently restore or overwrite edited manifests.

## Process and confidentiality

Scope and restore PATH, Go-related environment, TLS and output encoding. Use local Go toolchain selection, no user workspace, read-only module mode for builds, and dedicated Go caches. Never alter global Go configuration, disable module checksum verification or request credentials for a local build. Do not invoke release signing, upload or publishing jobs. Do not run newly generated encryption software on irreplaceable data without separate verification. Preserve upstream cryptographic and installer behavior rather than patching application code for build convenience.
