<#
.SYNOPSIS
    Runs a headless MT5 Strategy Tester smoke backtest using terminal64.exe /portable /config:...
.EXAMPLE
    .\run_backtest.ps1 -Mt5Dir "C:\MT5-Dev" -Expert "MyEA.ex5" -Symbol "XAUUSDm" -Period "M15" -FromDate "2026.11.01" -ToDate "2026.12.01"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Mt5Dir,

    [Parameter(Mandatory = $true)]
    [string]$Expert,

    [string]$DataDir = "",
    [switch]$Portable,
    [switch]$KeepTerminalOpen,
    [switch]$RestartIfRunning,
    [switch]$ReopenAfter,

    [string]$Symbol = "XAUUSDm",
    [string]$Period = "M15",
    [string]$FromDate = "",
    [string]$ToDate = "",
    [int]$Deposit = 10000,
    [string]$Currency = "USD",
    [string]$Leverage = "1:500",
    [ValidateSet(0, 1, 2, 3, 4)]
    [int]$Model = 1,
    [string]$ReportName = "",
    [string]$ExpertParameters = "",
    [int]$TimeoutSeconds = 300
)

$ErrorActionPreference = "Stop"

$terminal = Join-Path $Mt5Dir "terminal64.exe"
if (-not (Test-Path $terminal)) {
    Write-Error "terminal64.exe not found at: $terminal"
    exit 1
}

# Resolve DataDir (portable vs standard AppData)
if ([string]::IsNullOrWhiteSpace($DataDir)) {
    if ($Portable -or (Test-Path (Join-Path $Mt5Dir "MQL5\Experts"))) {
        $DataDir = $Mt5Dir
        $Portable = $true
    } else {
        $termRoot = Join-Path $env:APPDATA "MetaQuotes\Terminal"
        $normMt5 = $Mt5Dir.TrimEnd('\').ToLowerInvariant()
        $match = Get-ChildItem $termRoot -Directory -ErrorAction SilentlyContinue | Where-Object {
            $orig = Join-Path $_.FullName "origin.txt"
            (Test-Path $orig) -and (((Get-Content $orig -Encoding Unicode -ErrorAction SilentlyContinue) -join "").Trim().TrimEnd('\').ToLowerInvariant() -eq $normMt5)
        } | Select-Object -First 1
        $DataDir = if ($match) { $match.FullName } else { $Mt5Dir }
    }
}

# Default smoke window: last 30 days ending 2 days ago
if ([string]::IsNullOrWhiteSpace($ToDate)) {
    $ToDate = (Get-Date).AddDays(-2).ToString("yyyy.MM.dd")
}
if ([string]::IsNullOrWhiteSpace($FromDate)) {
    $FromDate = (Get-Date).AddDays(-32).ToString("yyyy.MM.dd")
}

$expertBase = [System.IO.Path]::GetFileNameWithoutExtension($Expert)
if ([string]::IsNullOrWhiteSpace($ReportName)) {
    $ReportName = "reports\${expertBase}_smoke"
}

$reportsDir = Join-Path $DataDir "reports"
if (-not (Test-Path $reportsDir)) {
    New-Item -ItemType Directory -Path $reportsDir -Force | Out-Null
}

$shutdownVal = if ($KeepTerminalOpen) { 0 } else { 1 }
$iniPath = Join-Path $DataDir "tester_smoke.ini"
$paramLine = if (-not [string]::IsNullOrWhiteSpace($ExpertParameters)) { "ExpertParameters=$ExpertParameters`r`n" } else { "" }
$iniContent = @"
[Tester]
Expert=$Expert
${paramLine}Symbol=$Symbol
Period=$Period
Model=$Model
ExecutionMode=0
Optimization=0
FromDate=$FromDate
ToDate=$ToDate
ForwardMode=0
Deposit=$Deposit
Currency=$Currency
Leverage=$Leverage
ProfitInPips=0
Visual=0
Report=$ReportName
ReplaceReport=1
ShutdownTerminal=$shutdownVal
UseLocal=1
UseRemote=0
UseCloud=0
"@

# Write ASCII for MT5 INI compatibility
[System.IO.File]::WriteAllText($iniPath, $iniContent, [System.Text.Encoding]::ASCII)

Write-Host "=== Running MT5 Smoke Backtest ===" -ForegroundColor Cyan
Write-Host "MT5 Dir  : $Mt5Dir (Portable=$Portable)"
Write-Host "Data Dir : $DataDir"
Write-Host "Expert   : $Expert"
Write-Host "Symbol   : $Symbol ($Period)"
Write-Host "Window   : $FromDate -> $ToDate"
Write-Host "Model    : $Model (1=1m OHLC, 4=Real Ticks)"
Write-Host "INI File : $iniPath"

$reportHtm = Join-Path $DataDir ($ReportName + ".htm")
$reportHtml = Join-Path $DataDir ($ReportName + ".html")
$reportXml = Join-Path $DataDir ($ReportName + ".xml")
foreach ($old in @($reportHtm, $reportHtml, $reportXml)) {
    if (Test-Path $old) { Remove-Item $old -Force -ErrorAction SilentlyContinue }
}

if ($RestartIfRunning) {
    $normExe = $terminal.ToLowerInvariant()
    $existing = Get-Process -Name "terminal64" -ErrorAction SilentlyContinue | Where-Object { $_.Path -and ($_.Path.ToLowerInvariant() -eq $normExe) }
    if ($existing) {
        Write-Host "Closing running MT5 instance (PID=$($existing.Id -join ',')) so /config can be applied..." -ForegroundColor Yellow
        $existing | ForEach-Object { $_.CloseMainWindow() | Out-Null }
        Start-Sleep -Seconds 3
        $still = Get-Process -Name "terminal64" -ErrorAction SilentlyContinue | Where-Object { $_.Path -and ($_.Path.ToLowerInvariant() -eq $normExe) }
        if ($still) {
            $still | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 2
        }
    }
}

$argStr = if ($Portable) { "/portable /config:`"$iniPath`"" } else { "/config:`"$iniPath`"" }
$proc = Start-Process -FilePath $terminal -ArgumentList $argStr -PassThru

if ($KeepTerminalOpen) {
    # Poll for report file creation when reusing an already-open terminal
    $elapsed = 0
    $foundReport = $null
    while ($elapsed -lt $TimeoutSeconds) {
        Start-Sleep -Seconds 2
        $elapsed += 2
        foreach ($candidate in @($reportHtm, $reportHtml, $reportXml)) {
            if (Test-Path $candidate) {
                $foundReport = $candidate
                break
            }
        }
        if ($foundReport) { break }
    }
} else {
    $finished = $proc.WaitForExit($TimeoutSeconds * 1000)
    if (-not $finished) {
        Write-Warning "MT5 Strategy Tester timed out after $TimeoutSeconds seconds. Stopping process..."
        try { $proc.Kill() } catch {}
        exit 1
    }
    $foundReport = $null
    foreach ($candidate in @($reportHtm, $reportHtml, $reportXml)) {
        if (Test-Path $candidate) {
            $foundReport = $candidate
            break
        }
    }
}

if ($ReopenAfter -and (-not $KeepTerminalOpen)) {
    $reopenScript = Join-Path $PSScriptRoot "reopen_mt5.ps1"
    if (Test-Path $reopenScript) {
        if ($Portable) {
            & $reopenScript -Mt5Dir $Mt5Dir -Portable
        } else {
            & $reopenScript -Mt5Dir $Mt5Dir
        }
    }
}

if ($foundReport) {
    Write-Host "[PASS] Backtest completed. Report: $foundReport" -ForegroundColor Green
    exit 0
} else {
    Write-Host "[WARN] Backtest finished but report file not found at $reportHtm. Check Tester\logs\." -ForegroundColor Yellow
    exit 2
}
