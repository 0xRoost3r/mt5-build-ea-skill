<#
.SYNOPSIS
    Creates or verifies an isolated Portable MetaTrader 5 instance for EA development and backtesting.
.EXAMPLE
    .\setup_mt5_instance.ps1 -TargetDir "C:\MT5-Dev"
#>
[CmdletBinding()]
param(
    [string]$SourceDir = "",
    [string]$TargetDir = "C:\MT5-Dev",
    [switch]$Force
)

$ErrorActionPreference = "Stop"

# Auto-detect SourceDir if omitted
if ([string]::IsNullOrWhiteSpace($SourceDir)) {
    $candidates = Get-ChildItem "C:\Program Files" -Directory -Filter "*MetaTrader 5*" -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName "terminal64.exe") }
    if ($candidates) {
        $SourceDir = $candidates[0].FullName
    } else {
        Write-Error "No existing MetaTrader 5 installation found in C:\Program Files. Install MT5 (Exness) first or pass -SourceDir."
        exit 1
    }
}

if (-not (Test-Path (Join-Path $SourceDir "terminal64.exe"))) {
    Write-Error "terminal64.exe not found in SourceDir: $SourceDir"
    exit 1
}

Write-Host "Source MT5 : $SourceDir" -ForegroundColor Cyan
Write-Host "Target Dir : $TargetDir" -ForegroundColor Cyan

if ((Test-Path (Join-Path $TargetDir "terminal64.exe")) -and (-not $Force)) {
    Write-Host "[OK] Portable MT5 instance already exists at $TargetDir." -ForegroundColor Green
} else {
    New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    Write-Host "Copying MT5 binaries to $TargetDir ..." -ForegroundColor Yellow

    # Copy core executables and DLLs (skip huge Bases/logs if any)
    $robocopyArgs = @(
        $SourceDir,
        $TargetDir,
        "/E",
        "/XD", "Logs", "Tester", "Bases", "history",
        "/R:2", "/W:1", "/NFL", "/NDL", "/NJH", "/NJS"
    )
    & robocopy @robocopyArgs | Out-Null
    if ($LASTEXITCODE -ge 8) {
        Write-Error "Robocopy failed with exit code $LASTEXITCODE"
        exit 1
    }
}

# Ensure standard portable subdirectories exist
$dirs = @(
    "MQL5\Experts",
    "MQL5\Include",
    "MQL5\Indicators",
    "reports",
    "Tester\logs"
)
foreach ($d in $dirs) {
    $full = Join-Path $TargetDir $d
    if (-not (Test-Path $full)) {
        New-Item -ItemType Directory -Path $full -Force | Out-Null
    }
}

# Ensure standard MQL5\Include (e.g. Trade\Trade.mqh) is populated from AppData if missing
if (-not (Test-Path (Join-Path $TargetDir "MQL5\Include\Trade\Trade.mqh"))) {
    $termRoot = Join-Path $env:APPDATA "MetaQuotes\Terminal"
    $normSrc = $SourceDir.TrimEnd('\').ToLowerInvariant()
    $match = Get-ChildItem $termRoot -Directory -ErrorAction SilentlyContinue | Where-Object {
        $orig = Join-Path $_.FullName "origin.txt"
        (Test-Path $orig) -and (((Get-Content $orig -Encoding Unicode -ErrorAction SilentlyContinue) -join "").Trim().TrimEnd('\').ToLowerInvariant() -eq $normSrc)
    } | Select-Object -First 1
    if ($match -and (Test-Path (Join-Path $match.FullName "MQL5\Include"))) {
        Write-Host "Syncing MQL5\Include standard library from $($match.FullName) ..." -ForegroundColor Yellow
        & robocopy (Join-Path $match.FullName "MQL5\Include") (Join-Path $TargetDir "MQL5\Include") /E /NFL /NDL /NJH /NJS /R:1 /W:1 | Out-Null
    }
}

$term = Join-Path $TargetDir "terminal64.exe"
$editor = Join-Path $TargetDir "MetaEditor64.exe"

Write-Host "`n[SUCCESS] Portable MT5 dev instance ready:" -ForegroundColor Green
Write-Host "  terminal64.exe   : $term (exists=$(Test-Path $term))"
Write-Host "  MetaEditor64.exe : $editor (exists=$(Test-Path $editor))"
Write-Host "  Experts folder   : $(Join-Path $TargetDir 'MQL5\Experts')"
Write-Host "`nNext step: Run `"$term`" /portable once to log in to Exness Demo and sync XAUUSDm/XAUUSD history, then close MT5." -ForegroundColor Yellow
exit 0
