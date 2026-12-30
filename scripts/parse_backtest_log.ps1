<#
.SYNOPSIS
    Parses MT5 Strategy Tester journal/agent logs (UTF-16LE) and HTML report for the LATEST run to verify EA runtime health and strategy logic.
.EXAMPLE
    .\parse_backtest_log.ps1 -Mt5Dir "C:\Program Files\MetaTrader 5" -StrategyType "grid"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Mt5Dir,

    [string]$DataDir = "",

    [string]$ReportPath = "",

    [ValidateSet("general", "grid", "scalper", "trend", "breakout")]
    [string]$StrategyType = "general",

    [int]$MinTrades = -1
)

$ErrorActionPreference = "Stop"

$terminalHash = ""
if ([string]::IsNullOrWhiteSpace($DataDir)) {
    if (Test-Path (Join-Path $Mt5Dir "Tester\logs")) {
        $DataDir = $Mt5Dir
    } else {
        $termRoot = Join-Path $env:APPDATA "MetaQuotes\Terminal"
        $normMt5 = $Mt5Dir.TrimEnd('\').ToLowerInvariant()
        $match = Get-ChildItem $termRoot -Directory -ErrorAction SilentlyContinue | Where-Object {
            $orig = Join-Path $_.FullName "origin.txt"
            (Test-Path $orig) -and (((Get-Content $orig -Encoding Unicode -ErrorAction SilentlyContinue) -join "").Trim().TrimEnd('\').ToLowerInvariant() -eq $normMt5)
        } | Select-Object -First 1
        if ($match) {
            $DataDir = $match.FullName
            $terminalHash = $match.Name
        } else {
            $DataDir = $Mt5Dir
        }
    }
} else {
    $leaf = Split-Path $DataDir -Leaf
    if ($leaf -match "^[0-9A-F]{32}$") { $terminalHash = $leaf }
}

if ($MinTrades -lt 0) {
    switch ($StrategyType) {
        "grid"     { $MinTrades = 5 }
        "scalper"  { $MinTrades = 10 }
        "trend"    { $MinTrades = 3 }
        "breakout" { $MinTrades = 3 }
        default    { $MinTrades = 1 }
    }
}

Write-Host "=== MT5 Backtest Log & Report Verification ===" -ForegroundColor Cyan
Write-Host "DataDir      : $DataDir"
Write-Host "StrategyType : $StrategyType (MinTrades=$MinTrades)"

$issues = New-Object System.Collections.Generic.List[string]

# 1. Locate latest Strategy Tester log (strict priority: Agent logs -> Tester\logs -> Terminal Logs; exclude metaeditor.log)
$latestLogObj = $null
if (-not [string]::IsNullOrWhiteSpace($terminalHash)) {
    $agentRoot = Join-Path $env:APPDATA "MetaQuotes\Tester\$terminalHash"
    if (Test-Path $agentRoot) {
        $latestLogObj = Get-ChildItem -Path "$agentRoot\Agent-*\logs\20*.log" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
    }
}
if (-not $latestLogObj) {
    foreach ($d in @((Join-Path $DataDir "Tester\logs"), (Join-Path $DataDir "Logs"))) {
        if (Test-Path $d) {
            $latestLogObj = Get-ChildItem -Path $d -Filter "20*.log" -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($latestLogObj) { break }
        }
    }
}
$latestLog = if ($latestLogObj) { $latestLogObj.FullName } else { $null }

if (-not $latestLog) {
    $issues.Add("No Strategy Tester or Agent log file found.")
} else {
    Write-Host "Journal Log  : $latestLog" -ForegroundColor Yellow
    $allLines = @(Get-Content -Path $latestLog -Encoding Unicode -ErrorAction SilentlyContinue)
    if ($allLines.Count -eq 0) {
        $allLines = @(Get-Content -Path $latestLog -ErrorAction SilentlyContinue)
    }

    # Slice from the LAST [EA_INIT] so previous runs on the same day do not contaminate counts
    $lastInitIdx = -1
    for ($i = $allLines.Count - 1; $i -ge 0; $i--) {
        if ($allLines[$i] -match "\[EA_INIT\]") {
            $lastInitIdx = $i
            break
        }
    }
    $lines = if ($lastInitIdx -ge 0) { @($allLines[$lastInitIdx..($allLines.Count - 1)]) } else { $allLines }

    $fatalPatterns = @(
        "INIT_FAILED",
        "INIT_PARAMETERS_INCORRECT",
        "array out of range",
        "zero divide",
        "invalid pointer",
        "stack overflow",
        "critical runtime error",
        "invalid stops",
        "unsupported filling mode",
        "invalid volume",
        "not enough money",
        "retcode=10014",
        "retcode=10015",
        "retcode=10016",
        "retcode=10019",
        "retcode=10030",
        "\[EA_ERROR\]"
    )
    $fatalRegex = ($fatalPatterns -join "|")
    $fatalMatches = @($lines | Where-Object { $_ -match $fatalRegex })

    $initLogs    = @($lines | Where-Object { $_ -match "\[EA_INIT\]" })
    $syncLogs    = @($lines | Where-Object { $_ -match "\[EA_SYNC\]" })
    $signalLogs  = @($lines | Where-Object { $_ -match "\[EA_SIGNAL\]" })
    $orderLogs   = @($lines | Where-Object { $_ -match "\[EA_ORDER\]" })
    $skipLogs    = @($lines | Where-Object { $_ -match "\[EA_SKIP\]" })
    $warnLogs    = @($lines | Where-Object { $_ -match "\[EA_WARN\]" })
    $summaryLogs = @($lines | Where-Object { $_ -match "\[EA_SUMMARY\]" })

    Write-Host ("Latest Run   : [EA_INIT]={0}, [EA_SYNC]={1}, [EA_SIGNAL]={2}, [EA_ORDER]={3}, [EA_SKIP]={4}, [EA_WARN]={5}, Errors={6}" -f `
        $initLogs.Count, $syncLogs.Count, $signalLogs.Count, $orderLogs.Count, $skipLogs.Count, $warnLogs.Count, $fatalMatches.Count)

    if ($initLogs.Count -gt 0) {
        Write-Host "Last [EA_INIT]   : $($initLogs[-1])" -ForegroundColor Gray
    }
    if ($summaryLogs.Count -gt 0) {
        Write-Host "Last [EA_SUMMARY]: $($summaryLogs[-1])" -ForegroundColor Gray
    }

    if ($fatalMatches.Count -gt 0) {
        $issues.Add("Found $($fatalMatches.Count) runtime/order error(s) in latest run log.")
        Write-Host "`n--- Sample Errors (up to 10) ---" -ForegroundColor Red
        $fatalMatches | Select-Object -First 10 | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
    }

    if ($skipLogs.Count -gt 0) {
        Write-Host "`n--- Sample [EA_SKIP] (up to 5) ---" -ForegroundColor DarkYellow
        $skipLogs | Select-Object -First 5 | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkYellow }
    }

    if ($warnLogs.Count -gt 0) {
        Write-Host "`n--- Sample [EA_WARN] (up to 5) ---" -ForegroundColor DarkCyan
        $warnLogs | Select-Object -First 5 | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkCyan }
    }
}

# 2. Parse HTML Report (if provided or auto-detected)
if ([string]::IsNullOrWhiteSpace($ReportPath)) {
    $reportsDir = Join-Path $DataDir "reports"
    if (Test-Path $reportsDir) {
        $latestRep = Get-ChildItem -Path $reportsDir -Filter "*.htm*" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($latestRep) { $ReportPath = $latestRep.FullName }
    }
}

$totalTrades = -1
if ($ReportPath -and (Test-Path $ReportPath)) {
    Write-Host "`nReport File  : $ReportPath" -ForegroundColor Yellow
    $html = Get-Content -Path $ReportPath -Raw -Encoding Unicode -ErrorAction SilentlyContinue
    if (-not $html -or $html -notmatch "<html") {
        $html = Get-Content -Path $ReportPath -Raw -ErrorAction SilentlyContinue
    }

    $plain = [regex]::Replace($html, "<[^>]+>", " ")
    $plain = [regex]::Replace($plain, "\s+", " ")

    if ($plain -match "Total Trades:\s*(\d+)") {
        $totalTrades = [int]$Matches[1]
        Write-Host "Total Trades : $totalTrades"
    }
    if ($plain -match "Total Net Profit:\s*([-\d\.\s]+)") {
        Write-Host "Net Profit   : $($Matches[1].Trim())"
    }
    if ($plain -match "Profit Factor:\s*([-\d\.]+)") {
        Write-Host "Profit Factor: $($Matches[1].Trim())"
    }
    if ($plain -match "Balance Drawdown Maximal:\s*([-\d\.\s%\(\)]+)") {
        Write-Host "Max Drawdown : $($Matches[1].Trim())"
    }
    if ($plain -match "Short Trades \(won %\):\s*(\d+)") {
        Write-Host "Short Trades : $([int]$Matches[1])"
    }
    if ($plain -match "Long Trades \(won %\):\s*(\d+)") {
        Write-Host "Long Trades  : $([int]$Matches[1])"
    }

    if ($totalTrades -lt $MinTrades) {
        $issues.Add("Total Trades ($totalTrades) is below minimum expected ($MinTrades) for StrategyType='$StrategyType'.")
    }
} else {
    $issues.Add("HTML backtest report not found. Cannot verify trade count and history.")
}

# 3. Final Verdict
Write-Host "`n=== Verification Verdict ===" -ForegroundColor Cyan
if ($issues.Count -eq 0) {
    Write-Host "[PASS] Smoke backtest log and report passed all verification checks." -ForegroundColor Green
    exit 0
} else {
    Write-Host "[FAIL] Verification failed with $($issues.Count) issue(s) -> Return to Step 3:" -ForegroundColor Red
    foreach ($iss in $issues) {
        Write-Host "  - $iss" -ForegroundColor Red
    }
    exit 1
}
