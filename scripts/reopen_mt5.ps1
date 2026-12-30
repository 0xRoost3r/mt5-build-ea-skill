<#
.SYNOPSIS
    Launches MetaTrader 5 (terminal64.exe) in a detached process so it stays open for the user after the shell exits.
.EXAMPLE
    .\reopen_mt5.ps1 -Mt5Dir "C:\Program Files\MetaTrader 5"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Mt5Dir,

    [switch]$Portable
)

$ErrorActionPreference = "Stop"

$terminal = Join-Path $Mt5Dir "terminal64.exe"
if (-not (Test-Path $terminal)) {
    Write-Error "terminal64.exe not found at: $terminal"
    exit 1
}

# Check if already running from this exact path
$normExe = $terminal.ToLowerInvariant()
$running = Get-Process -Name "terminal64" -ErrorAction SilentlyContinue | Where-Object {
    $_.Path -and ($_.Path.ToLowerInvariant() -eq $normExe)
}
if ($running) {
    Write-Host "[OK] MT5 is already running (PID=$($running.Id -join ',')): $terminal" -ForegroundColor Green
    exit 0
}

$cmdLine = if ($Portable) { "`"$terminal`" /portable" } else { "`"$terminal`"" }

# Use WMI/CIM Win32_Process.Create so the process spawns outside any shell Job Object
try {
    $res = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmdLine }
    if ($res.ReturnValue -eq 0) {
        Write-Host "[OK] Reopened MT5 detached (PID=$($res.ProcessId)): $cmdLine" -ForegroundColor Green
        exit 0
    }
    Write-Warning "Win32_Process.Create returned code $($res.ReturnValue). Falling back to explorer.exe..."
} catch {
    Write-Warning "CIM launch failed: $_. Falling back to explorer.exe..."
}

if ($Portable) {
    Start-Process -FilePath $terminal -ArgumentList "/portable"
} else {
    Start-Process -FilePath "explorer.exe" -ArgumentList "`"$terminal`""
}
Write-Host "[OK] Reopened MT5: $cmdLine" -ForegroundColor Green
exit 0
