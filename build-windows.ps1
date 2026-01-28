#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Build whatsapp-rust for Windows with static linking
.DESCRIPTION
    This script builds a statically-linked Windows executable that runs
    without requiring external DLLs (except Windows system DLLs).
.PARAMETER Target
    The Rust target triple (default: x86_64-pc-windows-msvc)
.PARAMETER Clean
    Clean build artifacts before building
.PARAMETER Verbose
    Show verbose output during build
.EXAMPLE
    .\build-windows.ps1
    .\build-windows.ps1 -Clean
    .\build-windows.ps1 -Target aarch64-pc-windows-msvc
#>

param(
    [string]$Target = "x86_64-pc-windows-msvc",
    [switch]$Clean,
    [switch]$Verbose
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

# ============== Banner ==============
Write-Host @"

    _      ____    __    _____ ____ __ __
   | | /| / / /__ / /__/ ___// __// // /
   | |/ |/ / / _ \/ __/\__ \/ _/ / _  /
   |__/|__/_/\___/\__//___/___//_//_/

   WhatsApp-Rust Windows Build Script
   Target: $Target

"@ -ForegroundColor Cyan

# ============== Preflight Checks ==============
Write-Host "[1/5] Checking prerequisites..." -ForegroundColor Yellow

# Check Rust installation
if (-not (Get-Command rustup -ErrorAction SilentlyContinue)) {
    Write-Host "ERROR: Rust not installed. Install from https://rustup.rs" -ForegroundColor Red
    exit 1
}
Write-Host "  * Rust is installed" -ForegroundColor Green

# Check target is installed
$installedTargets = rustup target list --installed
if ($installedTargets -notcontains $Target) {
    Write-Host "  * Installing target: $Target" -ForegroundColor Yellow
    rustup target add $Target
    if ($LASTEXITCODE -ne 0) {
        Write-Host "ERROR: Failed to add target $Target" -ForegroundColor Red
        exit 1
    }
}
Write-Host "  * Target $Target is available" -ForegroundColor Green

# ============== Clean (Optional) ==============
if ($Clean) {
    Write-Host "[2/5] Cleaning previous build..." -ForegroundColor Yellow
    cargo clean
    if ($LASTEXITCODE -ne 0) {
        Write-Host "WARNING: Clean failed, continuing anyway..." -ForegroundColor Yellow
    } else {
        Write-Host "  * Clean completed" -ForegroundColor Green
    }
} else {
    Write-Host "[2/5] Skipping clean (use -Clean to enable)" -ForegroundColor Gray
}

# ============== Build ==============
Write-Host "[3/5] Building release binary..." -ForegroundColor Yellow
Write-Host "  * This may take several minutes on first build" -ForegroundColor Gray

$buildArgs = @(
    "build",
    "--release",
    "--target", $Target
)

if ($Verbose) {
    $buildArgs += "-v"
}

$startTime = Get-Date
$env:RUSTFLAGS = "-C target-feature=+crt-static"

cargo @buildArgs
$buildExitCode = $LASTEXITCODE
$duration = (Get-Date) - $startTime

if ($buildExitCode -ne 0) {
    Write-Host "ERROR: Build failed with exit code $buildExitCode" -ForegroundColor Red
    exit $buildExitCode
}

Write-Host "  * Build completed in $($duration.ToString('mm\:ss'))" -ForegroundColor Green

# ============== Prepare Distribution ==============
Write-Host "[4/5] Preparing distribution..." -ForegroundColor Yellow

$distDir = ".\dist\windows-$($Target.Split('-')[0])"
$releaseDir = ".\target\$Target\release"

# Create dist directory
New-Item -ItemType Directory -Force -Path $distDir | Out-Null

# Copy executables
$exeFiles = Get-ChildItem "$releaseDir\*.exe" -ErrorAction SilentlyContinue
$copiedCount = 0

foreach ($exe in $exeFiles) {
    # Skip incremental build artifacts (names contain hashes)
    if ($exe.Name -match "^whatsapp[-_]rust.*\.exe$" -or $exe.Name -eq "whatsapp-rust.exe") {
        Copy-Item $exe.FullName $distDir
        $copiedCount++
        Write-Host "  * Copied: $($exe.Name)" -ForegroundColor Green
    }
}

# Also copy any example binaries
$exampleDir = "$releaseDir\examples"
if (Test-Path $exampleDir) {
    Get-ChildItem "$exampleDir\*.exe" -ErrorAction SilentlyContinue | ForEach-Object {
        Copy-Item $_.FullName $distDir
        $copiedCount++
        Write-Host "  * Copied example: $($_.Name)" -ForegroundColor Green
    }
}

if ($copiedCount -eq 0) {
    Write-Host "  * No standalone executables found (library-only build)" -ForegroundColor Yellow
}

# ============== Summary ==============
Write-Host "[5/5] Build Summary:" -ForegroundColor Yellow

$totalSize = 0
Get-ChildItem "$distDir\*.exe" -ErrorAction SilentlyContinue | ForEach-Object {
    $sizeMB = [math]::Round($_.Length / 1MB, 2)
    $totalSize += $_.Length
    Write-Host "  * $($_.Name): $sizeMB MB" -ForegroundColor White
}

if ($totalSize -gt 0) {
    Write-Host ""
    Write-Host "Total size: $([math]::Round($totalSize / 1MB, 2)) MB" -ForegroundColor Cyan
}

# Verify static linking (Windows only)
if ($IsWindows -and (Get-Command dumpbin -ErrorAction SilentlyContinue)) {
    Write-Host ""
    Write-Host "Verifying static linking..." -ForegroundColor Yellow

    $mainExe = Get-ChildItem "$distDir\*.exe" | Select-Object -First 1
    if ($mainExe) {
        $deps = & dumpbin /dependents $mainExe.FullName 2>&1
        $crtDeps = $deps | Where-Object { $_ -match "VCRUNTIME|MSVCP|ucrtbase" }

        if ($crtDeps) {
            Write-Host "  WARNING: CRT dependencies found (not fully static):" -ForegroundColor Yellow
            $crtDeps | ForEach-Object { Write-Host "    $_" -ForegroundColor Yellow }
        } else {
            Write-Host "  * Binary is statically linked" -ForegroundColor Green
        }
    }
}

Write-Host ""
Write-Host "Build Complete!" -ForegroundColor Cyan
Write-Host "Output directory: $((Resolve-Path $distDir).Path)" -ForegroundColor White
Write-Host ""

exit 0
