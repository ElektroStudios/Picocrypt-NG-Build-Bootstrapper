# Build and deployment

## Build sequence

After explicit target selection and confirmation, acquire source/cache locks, read current requirements, resolve Go and GCC/Binutils, then provision NSIS only for `All` and `Installer` and UPX only for `-Compress`. Use the selected Windows amd64 toolchain with CGO_ENABLED=1 and GOAMD64=v1. Keep toolchain and Go settings process-local. `go mod download` and `go mod verify` reuse persistent module/build caches; do not replace them with `go get`, update dependencies or clean the cache on every build. Compare `go.mod` and `go.sum` hashes before and after the pipeline, and fail without publishing if they changed.

## GUI

Compile the real `dist/windows/gui_resources.rc` using selected `windres.exe` and GCC preprocessor, output COFF x86-64 to unique scratch storage. Preserve the upstream icons, manifest and version resource. Move the object to `src/cmd/picocrypt/gui_windows_amd64.syso` only if no prior object exists. Delete only the object owned by the current build, in `finally`. Build `./cmd/picocrypt` from `src` with `-tags migrated_fynedo`, `-ldflags '-s -w -H=windowsgui -extldflags=-static'` as currently used upstream. Check `FileVersion` against `VERSION` and `ProductName` against the current upstream product name before compression. Do not invent equivalent resources or silently skip them. Current validation is not full LLVM PE resource verification.

## CLI

Use `-tags cli`, `-ldflags '-s -w -extldflags=-static'` and current upstream CGO/GOAMD64 configuration. Do not use the legacy Windows CLI path or introduce GUI resource objects into CLI output. Build GUI then CLI so the temporary GUI object has been removed. Keep the upstream entry point and output names synchronized.

## Optional compression and installer

Compress only selected GUI and CLI with verified matching UPX using the upstream LZMA mode when explicitly requested. Do not modify previous builds. Both `All` and `Installer` package the actual upstream `dist/windows/installer.nsi` with `-WX -V4 -DVERSION=<version>` and an absolute script path so `${__FILEDIR__}` resolves correctly. Keep the unsigned installer route; do not enable external signed-uninstaller import/export. Temporarily back up any existing regular source-tree binaries at the two input paths and setup output path. Never overwrite directories or links. Stage new binaries, run NSIS, verify size range, copy output to private distribution stage, and restore originals in `finally`. If restoration fails, retain backups and report their path. Forced termination can leave source artifacts and backups; never claim full crash recovery.

## Artifact validation

Validate exactly the selected output set, required sizes and MZ headers. NSIS uses its own installer stub; do not assume every executable has an x64 PE machine type. Record source version, revision where available, compiler/tool information, target, compression, UTC timestamp, sizes and SHA-256 in `build-info.txt`. Move the private stage to a timestamped directory for external output only. Use Publish-CheckoutFiles for native paths after validation. A generated hash and MZ header check are not signature verification or functional testing. Preserve old distributions and clean only current staging paths.

## Compiler paths containing spaces

Place the verified MinGW bin directory first on the temporary process PATH. Use CC=gcc.exe for CGO and --preprocessor=gcc.exe with separate --preprocessor-arg options for windres. Never embed a quoted path and switches in one native argument. Reject a shadow compiler in dist/windows.

For Installer, build and validate both NSIS inputs in a private sibling work directory. Move only Setup into the publication stage. Clean the work directory on success and failure. Preserve pre-existing source binaries. Keep the report limited to published artifacts.
