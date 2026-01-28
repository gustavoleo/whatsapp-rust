# Windows Build Guide

This guide explains how to build whatsapp-rust for Windows, producing a statically-linked executable that runs without external DLL dependencies.

## Prerequisites

### On Windows

1. **Rust** - Install from [rustup.rs](https://rustup.rs)
2. **Visual Studio Build Tools** - Install "Desktop development with C++" workload
   - Or use the full Visual Studio IDE

### On Linux (Cross-Compilation)

1. **Rust** - Install from [rustup.rs](https://rustup.rs)
2. **MinGW-w64** toolchain:
   ```bash
   # Ubuntu/Debian
   sudo apt install mingw-w64

   # Fedora
   sudo dnf install mingw64-gcc

   # Arch Linux
   sudo pacman -S mingw-w64-gcc
   ```

## Quick Build

### Windows (PowerShell)

```powershell
# Add the Windows target
rustup target add x86_64-pc-windows-msvc

# Build with static CRT
$env:RUSTFLAGS="-C target-feature=+crt-static"
cargo build --release --target x86_64-pc-windows-msvc

# Or use the build script
.\build-windows.ps1
```

### Linux (Cross-Compile)

```bash
# Add the Windows target
rustup target add x86_64-pc-windows-gnu

# Build
RUSTFLAGS="-C target-feature=+crt-static" \
cargo build --release --target x86_64-pc-windows-gnu

# Or use the build script
./cross-build-windows.sh
```

## Build Output

The compiled binaries will be in:

- **Windows MSVC**: `target/x86_64-pc-windows-msvc/release/`
- **Windows GNU**: `target/x86_64-pc-windows-gnu/release/`

## Build Scripts

| Script | Platform | Description |
|--------|----------|-------------|
| `build-windows.ps1` | Windows | PowerShell build script |
| `cross-build-windows.sh` | Linux | Cross-compilation script |
| `test-loop.ps1` | Windows | Build + test loop with error analysis |

### Using build-windows.ps1

```powershell
# Basic build
.\build-windows.ps1

# Clean build
.\build-windows.ps1 -Clean

# Verbose output
.\build-windows.ps1 -Verbose

# ARM64 Windows (if supported)
.\build-windows.ps1 -Target aarch64-pc-windows-msvc
```

### Using cross-build-windows.sh

```bash
# Basic build
./cross-build-windows.sh

# Clean before building
./cross-build-windows.sh --clean
```

## Windows Example

A Windows-optimized example is provided:

```powershell
# Build the example
cargo build --release --example windows_bot --features signal --target x86_64-pc-windows-msvc

# Run
.\target\x86_64-pc-windows-msvc\release\examples\windows_bot.exe
```

The example:
- Stores data in `%LOCALAPPDATA%\whatsapp-rust\`
- Handles Ctrl+C gracefully
- Responds to "ping" messages with "pong"

## Static Linking Verification

To verify the binary is statically linked (Windows only):

```powershell
# Find dumpbin
$dumpbin = (Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft Visual Studio\*\*\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe" -Recurse | Select-Object -First 1).FullName

# Check dependencies
& $dumpbin /dependents .\target\x86_64-pc-windows-msvc\release\whatsapp-rust.exe
```

A properly statically-linked binary should only depend on Windows system DLLs:
- `KERNEL32.dll`
- `ADVAPI32.dll`
- `WS2_32.dll`
- `BCRYPT.dll`
- `ntdll.dll`

It should **NOT** depend on:
- `VCRUNTIME*.dll`
- `MSVCP*.dll`
- `ucrtbase.dll`

## Troubleshooting

### "could not find native static library"

Ensure the `bundled` feature is enabled for SQLite:

```toml
# In storages/sqlite-storage/Cargo.toml
libsqlite3-sys = { version = "0.32", features = ["bundled"] }
```

### Linking errors with OpenSSL

This project uses `rustls` instead of OpenSSL, so you shouldn't encounter OpenSSL errors. If you do, check that all TLS dependencies use `rustls`:

```toml
# Use rustls, not native-tls
tokio-tungstenite = { version = "...", features = ["rustls-tls-webpki-roots"] }
ureq = { version = "...", features = ["rustls"] }
```

### Binary still depends on VCRUNTIME

1. Ensure `RUSTFLAGS` is set correctly:
   ```powershell
   $env:RUSTFLAGS="-C target-feature=+crt-static"
   ```

2. Check `.cargo/config.toml` has the correct target configuration

3. Clean and rebuild:
   ```powershell
   cargo clean
   cargo build --release --target x86_64-pc-windows-msvc
   ```

### Cross-compilation fails at linking

Install MinGW-w64 and ensure `x86_64-w64-mingw32-gcc` is in your PATH:

```bash
which x86_64-w64-mingw32-gcc
```

## CI/CD

The project includes a GitHub Actions workflow for Windows builds:

- `.github/workflows/windows-build.yml`

This workflow:
1. Builds on Windows with MSVC
2. Cross-compiles from Linux with MinGW
3. Runs tests
4. Verifies static linking
5. Uploads artifacts
6. Creates releases on tags

## Binary Size

Expected sizes for release builds:

| Build Type | Approximate Size |
|------------|------------------|
| x86_64-pc-windows-msvc | 5-15 MB |
| x86_64-pc-windows-gnu | 5-15 MB |

Sizes may vary based on:
- Included features
- LTO settings
- Debug symbols (should be stripped in release)

## System Requirements

The built binary should run on:
- Windows 10 version 1607 or later
- Windows 11
- Windows Server 2016 or later

No additional runtime installation required.
