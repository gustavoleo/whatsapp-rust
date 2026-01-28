#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Automated test loop with error analysis for Windows builds
.DESCRIPTION
    Runs build and tests in a loop. If failures occur, analyzes errors
    and generates fix prompts for troubleshooting.
.PARAMETER MaxRetries
    Maximum number of rebuild attempts (default: 3)
.PARAMETER Target
    Rust target triple (default: x86_64-pc-windows-msvc)
.PARAMETER SkipTests
    Skip running tests after build
.EXAMPLE
    .\test-loop.ps1
    .\test-loop.ps1 -MaxRetries 5
    .\test-loop.ps1 -SkipTests
#>

param(
    [int]$MaxRetries = 3,
    [string]$Target = "x86_64-pc-windows-msvc",
    [switch]$SkipTests
)

$ErrorActionPreference = "Continue"
$Script:BuildAttempt = 0
$Script:ErrorHistory = @()

# Configuration
$CONFIG = @{
    Target = $Target
    RustFlags = "-C target-feature=+crt-static"
    LogDir = ".\build-logs"
}

# ============== Helper Functions ==============

function Write-Step {
    param([string]$Message, [string]$Color = "Cyan")
    Write-Host "`n[$((Get-Date).ToString('HH:mm:ss'))] $Message" -ForegroundColor $Color
}

function Write-Success {
    param([string]$Message)
    Write-Host "  [OK] $Message" -ForegroundColor Green
}

function Write-Failure {
    param([string]$Message)
    Write-Host "  [FAIL] $Message" -ForegroundColor Red
}

function Write-Warning {
    param([string]$Message)
    Write-Host "  [WARN] $Message" -ForegroundColor Yellow
}

function Initialize-LogDirectory {
    New-Item -ItemType Directory -Force -Path $CONFIG.LogDir | Out-Null
}

function Save-ErrorLog {
    param([string]$Phase, [string]$Output, [int]$ExitCode)

    $timestamp = (Get-Date).ToString('yyyyMMdd_HHmmss')
    $logFile = Join-Path $CONFIG.LogDir "${Phase}_${timestamp}.log"

    $logContent = @"
=== Build Error Log ===
Phase: $Phase
Timestamp: $(Get-Date)
Exit Code: $ExitCode
Attempt: $Script:BuildAttempt
Target: $($CONFIG.Target)

=== Output ===
$Output
"@

    $logContent | Out-File -FilePath $logFile -Encoding UTF8
    return $logFile
}

# ============== Build Functions ==============

function Invoke-Build {
    Write-Step "Building (Attempt $Script:BuildAttempt of $MaxRetries)"

    $env:RUSTFLAGS = $CONFIG.RustFlags

    $buildOutput = cargo build --release --target $CONFIG.Target 2>&1 | Out-String
    $buildExitCode = $LASTEXITCODE

    if ($buildExitCode -eq 0) {
        Write-Success "Build completed successfully"
        return @{ Success = $true; Output = $buildOutput }
    } else {
        Write-Failure "Build failed with exit code $buildExitCode"
        $logFile = Save-ErrorLog -Phase "build" -Output $buildOutput -ExitCode $buildExitCode
        return @{ Success = $false; Output = $buildOutput; LogFile = $logFile; ExitCode = $buildExitCode }
    }
}

function Invoke-Tests {
    Write-Step "Running Tests"

    $testOutput = cargo test --release --target $CONFIG.Target 2>&1 | Out-String
    $testExitCode = $LASTEXITCODE

    if ($testExitCode -eq 0) {
        Write-Success "All tests passed"
        return @{ Success = $true; Output = $testOutput }
    } else {
        Write-Failure "Tests failed with exit code $testExitCode"
        $logFile = Save-ErrorLog -Phase "test" -Output $testOutput -ExitCode $testExitCode
        return @{ Success = $false; Output = $testOutput; LogFile = $logFile; ExitCode = $testExitCode }
    }
}

function Test-StaticLinking {
    Write-Step "Verifying Static Linking"

    $binaryPath = ".\target\$($CONFIG.Target)\release"
    $exeFiles = Get-ChildItem -Path $binaryPath -Filter "*.exe" -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -notmatch "\.d$" }

    if (-not $exeFiles) {
        Write-Warning "No binaries found to verify"
        return @{ Success = $true; Skipped = $true }
    }

    $vsPath = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath 2>$null
    $dumpbin = $null

    if ($vsPath) {
        $dumpbin = Get-ChildItem "$vsPath\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    }

    if (-not $dumpbin) {
        Write-Warning "dumpbin not available, skipping detailed check"
        return @{ Success = $true; Skipped = $true }
    }

    $allStatic = $true
    foreach ($exe in $exeFiles) {
        $deps = & $dumpbin.FullName /dependents $exe.FullName 2>&1 | Out-String

        $crtDeps = @("VCRUNTIME", "MSVCP", "ucrtbase") | Where-Object { $deps -match $_ }

        if ($crtDeps) {
            Write-Warning "$($exe.Name) has CRT dependencies: $($crtDeps -join ', ')"
            $allStatic = $false
        } else {
            Write-Success "$($exe.Name) is statically linked"
        }
    }

    return @{ Success = $allStatic }
}

function Get-ErrorAnalysis {
    param([string]$BuildOutput)

    $analysis = @{
        ErrorType = "Unknown"
        Suggestions = @()
    }

    # Analyze error patterns
    if ($BuildOutput -match "could not find native static library") {
        $analysis.ErrorType = "MissingNativeLibrary"
        $analysis.Suggestions += "Ensure 'bundled' feature is enabled for native dependencies"
    }
    elseif ($BuildOutput -match "linking with .* failed") {
        $analysis.ErrorType = "LinkError"
        $analysis.Suggestions += "Check .cargo/config.toml for correct linker settings"
        $analysis.Suggestions += "Ensure static CRT is enabled"
    }
    elseif ($BuildOutput -match "error\[E") {
        $analysis.ErrorType = "CompileError"
        $analysis.Suggestions += "Fix Rust compilation errors in source code"
    }
    elseif ($BuildOutput -match "feature .* is not enabled") {
        $analysis.ErrorType = "MissingFeature"
        $analysis.Suggestions += "Enable required feature in Cargo.toml"
    }

    return $analysis
}

# ============== Main Test Loop ==============

function Start-TestLoop {
    Write-Host @"

    WhatsApp-Rust Windows Build Test Loop
    =====================================
    Target: $($CONFIG.Target)
    Max Retries: $MaxRetries

"@ -ForegroundColor Cyan

    Initialize-LogDirectory

    $overallSuccess = $false

    for ($Script:BuildAttempt = 1; $Script:BuildAttempt -le $MaxRetries; $Script:BuildAttempt++) {
        Write-Host "`n" + ("=" * 50) -ForegroundColor White
        Write-Host "ATTEMPT $Script:BuildAttempt OF $MaxRetries" -ForegroundColor Cyan
        Write-Host ("=" * 50) -ForegroundColor White

        # Build
        $buildResult = Invoke-Build

        if (-not $buildResult.Success) {
            $analysis = Get-ErrorAnalysis -BuildOutput $buildResult.Output

            Write-Host "`nError Analysis:" -ForegroundColor Yellow
            Write-Host "  Type: $($analysis.ErrorType)" -ForegroundColor Red
            foreach ($suggestion in $analysis.Suggestions) {
                Write-Host "  - $suggestion" -ForegroundColor Yellow
            }

            $Script:ErrorHistory += @{
                Attempt = $Script:BuildAttempt
                Phase = "build"
                ErrorType = $analysis.ErrorType
            }

            if ($Script:BuildAttempt -lt $MaxRetries) {
                Write-Host "`nRetrying in 5 seconds..." -ForegroundColor Yellow
                Start-Sleep -Seconds 5
            }
            continue
        }

        # Tests (optional)
        if (-not $SkipTests) {
            $testResult = Invoke-Tests

            if (-not $testResult.Success) {
                $Script:ErrorHistory += @{
                    Attempt = $Script:BuildAttempt
                    Phase = "test"
                    ErrorType = "TestFailure"
                }

                if ($Script:BuildAttempt -lt $MaxRetries) {
                    Write-Host "`nRetrying in 5 seconds..." -ForegroundColor Yellow
                    Start-Sleep -Seconds 5
                }
                continue
            }
        }

        # Static linking verification
        $linkResult = Test-StaticLinking

        if (-not $linkResult.Success -and -not $linkResult.Skipped) {
            Write-Warning "Static linking verification failed"
            $Script:ErrorHistory += @{
                Attempt = $Script:BuildAttempt
                Phase = "linking"
                ErrorType = "DynamicCRT"
            }
            continue
        }

        # All checks passed!
        $overallSuccess = $true
        break
    }

    # Final Report
    Write-Host "`n" + ("=" * 50) -ForegroundColor White

    if ($overallSuccess) {
        Write-Host @"

    BUILD SUCCESSFUL!
    =================

"@ -ForegroundColor Green

        $binaryPath = ".\target\$($CONFIG.Target)\release"
        $exeFiles = Get-ChildItem -Path $binaryPath -Filter "*.exe" -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -notmatch "\.d$" }

        Write-Host "Build Artifacts:" -ForegroundColor Cyan
        foreach ($exe in $exeFiles) {
            $size = [math]::Round($exe.Length / 1MB, 2)
            Write-Host "  $($exe.Name): $size MB" -ForegroundColor Green
        }

        return 0
    } else {
        Write-Host @"

    BUILD FAILED!
    =============
    Max retries ($MaxRetries) exceeded

"@ -ForegroundColor Red

        Write-Host "Error History:" -ForegroundColor Yellow
        foreach ($error in $Script:ErrorHistory) {
            Write-Host "  Attempt $($error.Attempt): [$($error.Phase)] $($error.ErrorType)" -ForegroundColor Red
        }

        Write-Host "`nLogs saved to: $($CONFIG.LogDir)" -ForegroundColor Yellow
        return 1
    }
}

# Run the test loop
exit (Start-TestLoop)
