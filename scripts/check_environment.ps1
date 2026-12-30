<#
.SYNOPSIS
    Checks local Windows environment for MT5 instances, MetaEditor64, Node.js, Python/uv, and MCP configs.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = "SilentlyContinue"

Write-Host "=== MT5 Build EA Environment Check ===" -ForegroundColor Cyan

function Resolve-Mt5DataDir([string]$Mt5Dir) {
    if (Test-Path (Join-Path $Mt5Dir "MQL5\Experts")) { return $Mt5Dir }
    $termRoot = Join-Path $env:APPDATA "MetaQuotes\Terminal"
    $normMt5 = $Mt5Dir.TrimEnd('\').ToLowerInvariant()
    $match = Get-ChildItem $termRoot -Directory -ErrorAction SilentlyContinue | Where-Object {
        $orig = Join-Path $_.FullName "origin.txt"
        (Test-Path $orig) -and (((Get-Content $orig -Encoding Unicode -ErrorAction SilentlyContinue) -join "").Trim().TrimEnd('\').ToLowerInvariant() -eq $normMt5)
    } | Select-Object -First 1
    if ($match) { return $match.FullName }
    return "(not initialized)"
}

# 0. Detect currently RUNNING MT5 instances (Priority 1)
Write-Host "`n[0] Running MT5 Instances (Prioritized - already logged in):" -ForegroundColor Yellow
$runningProcs = Get-Process -Name "terminal64" -ErrorAction SilentlyContinue
if (-not $runningProcs) {
    Write-Host "  [NONE] No MT5 terminal64.exe is currently running." -ForegroundColor DarkGray
} else {
    foreach ($p in $runningProcs) {
        $exePath = $p.Path
        $dirPath = if ($exePath) { Split-Path $exePath -Parent } else { "(unknown)" }
        $dataDir = if ($exePath) { Resolve-Mt5DataDir $dirPath } else { "(unknown)" }
        Write-Host ("  [RUNNING] PID={0} | {1} | DataDir={2}" -f $p.Id, $dirPath, $dataDir) -ForegroundColor Green
    }
}

# 1. Detect MT5 installations
$searchRoots = @(
    "C:\MT5-Dev",
    "C:\Program Files",
    "C:\Program Files (x86)"
)
$mt5Dirs = @()

foreach ($root in $searchRoots) {
    if (-not (Test-Path $root)) { continue }
    if ((Test-Path (Join-Path $root "terminal64.exe")) -and (Test-Path (Join-Path $root "MetaEditor64.exe"))) {
        $mt5Dirs += $root
    } else {
        $sub = Get-ChildItem -Path $root -Directory -Filter "*MetaTrader*" -ErrorAction SilentlyContinue
        foreach ($d in $sub) {
            if (Test-Path (Join-Path $d.FullName "terminal64.exe")) {
                $mt5Dirs += $d.FullName
            }
        }
    }
}

Write-Host "`n[1] MT5 Installations:" -ForegroundColor Yellow
if ($mt5Dirs.Count -eq 0) {
    Write-Host "  [MISSING] No MetaTrader 5 installation found." -ForegroundColor Red
} else {
    foreach ($dir in ($mt5Dirs | Select-Object -Unique)) {
        $hasEditor = Test-Path (Join-Path $dir "MetaEditor64.exe")
        $hasExperts = Test-Path (Join-Path $dir "MQL5\Experts")
        Write-Host ("  [OK] {0} (MetaEditor64={1}, PortableMQL5={2})" -f $dir, $hasEditor, $hasExperts) -ForegroundColor Green
    }
}

# 2. Check Toolchains for MCP Servers
Write-Host "`n[2] Toolchains (for MCP MetaEditor & MCP MetaTrader):" -ForegroundColor Yellow
$tools = @("node", "npm", "python", "uv", "uvx", "git")
foreach ($t in $tools) {
    $cmd = Get-Command $t -ErrorAction SilentlyContinue
    if ($cmd) {
        $ver = (& $t --version 2>&1 | Select-Object -First 1)
        Write-Host ("  [OK] {0}: {1}" -f $t, $ver) -ForegroundColor Green
    } else {
        Write-Host ("  [MISSING] {0} not found in PATH" -f $t) -ForegroundColor DarkYellow
    }
}

# 3. Check MCP Configs
Write-Host "`n[3] MCP Config Locations:" -ForegroundColor Yellow
$mcpPaths = @(
    (Join-Path $env:USERPROFILE ".gemini\config\mcp_config.json"),
    (Join-Path $env:APPDATA "Claude\claude_desktop_config.json")
)
foreach ($p in $mcpPaths) {
    if (Test-Path $p) {
        $raw = Get-Content $p -Raw -ErrorAction SilentlyContinue
        $hasMetaEditor = $raw -match "metaeditor"
        $hasMt5 = $raw -match "metatrader|mt5mcp"
        Write-Host ("  [FOUND] {0} (MetaEditorMCP={1}, MT5MCP={2})" -f $p, $hasMetaEditor, $hasMt5) -ForegroundColor Green
    } else {
        Write-Host ("  [NONE]  {0}" -f $p) -ForegroundColor DarkGray
    }
}

Write-Host "`n[Summary] CLI fallback scripts are always available even if MCP servers are not configured." -ForegroundColor Cyan
exit 0
