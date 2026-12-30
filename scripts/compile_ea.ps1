<#
.SYNOPSIS
    Compiles an MQL5 source file (.mq5) using MetaEditor64.exe and parses the UTF-16LE compiler log.
.EXAMPLE
    .\compile_ea.ps1 -Mt5Dir "C:\MT5-Dev" -SourceFile "C:\MT5-Dev\MQL5\Experts\MyEA.mq5"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Mt5Dir,

    [Parameter(Mandatory = $true)]
    [string]$SourceFile,

    [string]$DataDir = "",

    [switch]$FailOnWarnings
)

$ErrorActionPreference = "Stop"

$metaEditor = Join-Path $Mt5Dir "MetaEditor64.exe"
if ([string]::IsNullOrWhiteSpace($DataDir)) {
    # Auto-detect AppData Terminal DataDir if not portable
    if (Test-Path (Join-Path $Mt5Dir "MQL5\Include")) {
        $DataDir = $Mt5Dir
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
$includeDir = Join-Path $DataDir "MQL5"

if (-not (Test-Path $metaEditor)) {
    Write-Error "MetaEditor64.exe not found at: $metaEditor"
    exit 1
}
if (-not (Test-Path $SourceFile)) {
    Write-Error "Source file not found: $SourceFile"
    exit 1
}

$SourceFile = (Resolve-Path $SourceFile).Path
$logFile = [System.IO.Path]::ChangeExtension($SourceFile, ".log")
$ex5File = [System.IO.Path]::ChangeExtension($SourceFile, ".ex5")

if (Test-Path $logFile) { Remove-Item $logFile -Force }

Write-Host "Compiling: $SourceFile" -ForegroundColor Cyan
$argList = "/compile:`"$SourceFile`" /inc:`"$includeDir`" /log:`"$logFile`""
$proc = Start-Process -FilePath $metaEditor -ArgumentList $argList -Wait -PassThru -NoNewWindow

if (-not (Test-Path $logFile)) {
    Write-Error "Compiler did not generate log file: $logFile (ExitCode=$($proc.ExitCode))"
    exit 1
}

# MetaEditor64 writes UTF-16LE logs
$logContent = Get-Content -Path $logFile -Encoding Unicode -ErrorAction SilentlyContinue
if (-not $logContent) {
    $logContent = Get-Content -Path $logFile -ErrorAction SilentlyContinue
}

Write-Host "`n--- MetaEditor Compiler Log ---" -ForegroundColor Yellow
$logContent | ForEach-Object { Write-Host $_ }
Write-Host "-------------------------------`n" -ForegroundColor Yellow

$summaryLine = ($logContent | Where-Object { $_ -match "Result:\s+(\d+)\s+errors?,\s+(\d+)\s+warnings?" } | Select-Object -Last 1)
if (-not $summaryLine) {
    Write-Error "Could not parse compiler result line from log."
    exit 1
}

$errors = [int]$Matches[1]
$warnings = [int]$Matches[2]
$ex5Exists = Test-Path $ex5File

Write-Host ("Compile Summary: {0} errors, {1} warnings | .ex5 exists: {2}" -f $errors, $warnings, $ex5Exists) -ForegroundColor Cyan

if ($errors -gt 0 -or (-not $ex5Exists)) {
    Write-Host "[FAIL] Compilation failed. Fix errors in Step 3 and recompile." -ForegroundColor Red
    exit 1
}

if ($FailOnWarnings -and $warnings -gt 0) {
    Write-Host "[FAIL] Compilation produced warnings and -FailOnWarnings is set." -ForegroundColor Red
    exit 2
}

Write-Host "[PASS] Compiled successfully -> $ex5File" -ForegroundColor Green
exit 0
