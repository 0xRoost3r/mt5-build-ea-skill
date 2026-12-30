<#
.SYNOPSIS
    Automated QA verification suite for the mt5-build-ea-skill repository.
    Checks required files, PowerShell syntax, JSON validity, Markdown relative links,
    personal data leaks, and MQL5 compilation (0 errors, 0 warnings) if MT5 is installed.
#>
[CmdletBinding()]
param(
    [switch]$SkipMqlCompile
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$failures = New-Object System.Collections.Generic.List[string]

Write-Host "=== QA Verification Suite: mt5-build-ea-skill ===" -ForegroundColor Cyan
Write-Host "Repo Root: $repoRoot`n"

# 1. Required files check
Write-Host "[1/6] Checking required public repository files..." -ForegroundColor Yellow
$requiredFiles = @(
    "SKILL.md",
    "README.md",
    "LICENSE",
    ".gitignore",
    "assets\hero-banner.png",
    "assets\pipeline-demo.gif",
    ".agents\skills\mt5-build-ea\SKILL.md",
    "references\mcp_setup.md",
    "references\xauusd_exness_guide.md",
    "references\backtest_verification.md",
    "templates\ea_template.mq5",
    "templates\tester.ini",
    "templates\mcp_config.json",
    "examples\XAUUSD_DCAMartingaleBuy.mq5",
    "scripts\check_environment.ps1",
    "scripts\setup_mt5_instance.ps1",
    "scripts\compile_ea.ps1",
    "scripts\run_backtest.ps1",
    "scripts\parse_backtest_log.ps1",
    "scripts\reopen_mt5.ps1"
)
foreach ($rel in $requiredFiles) {
    $full = Join-Path $repoRoot $rel
    if (-not (Test-Path $full)) {
        $failures.Add("Missing required file: $rel")
        Write-Host "  [FAIL] Missing: $rel" -ForegroundColor Red
    }
}
if ($failures.Count -eq 0) { Write-Host "  [OK] All $($requiredFiles.Count) required files present." -ForegroundColor Green }

# 2. PowerShell syntax check
Write-Host "`n[2/6] Checking PowerShell syntax across scripts/*.ps1..." -ForegroundColor Yellow
$psFiles = Get-ChildItem (Join-Path $repoRoot "scripts") -Filter "*.ps1"
foreach ($f in $psFiles) {
    $tok = $null; $err = $null
    [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tok, [ref]$err) | Out-Null
    if ($err.Count -gt 0) {
        $failures.Add("PowerShell syntax error in $($f.Name): $($err -join '; ')")
        Write-Host "  [FAIL] $($f.Name)" -ForegroundColor Red
    } else {
        Write-Host "  [OK] $($f.Name)" -ForegroundColor Green
    }
}

# 3. JSON validity check
Write-Host "`n[3/6] Checking JSON validity..." -ForegroundColor Yellow
$jsonFiles = Get-ChildItem $repoRoot -Recurse -Filter "*.json"
foreach ($f in $jsonFiles) {
    try {
        Get-Content $f.FullName -Raw | ConvertFrom-Json | Out-Null
        Write-Host "  [OK] $($f.FullName.Substring($repoRoot.Length + 1))" -ForegroundColor Green
    } catch {
        $failures.Add("Invalid JSON in $($f.FullName): $_")
        Write-Host "  [FAIL] $($f.Name): $_" -ForegroundColor Red
    }
}

# 4. Markdown relative links check
Write-Host "`n[4/6] Checking Markdown relative links..." -ForegroundColor Yellow
$mdFiles = Get-ChildItem $repoRoot -Recurse -Filter "*.md"
$linkCount = 0
foreach ($f in $mdFiles) {
    $content = Get-Content $f.FullName -Raw
    $matches = [regex]::Matches($content, '\[[^\]]+\]\(([^)#]+)(?:#[^)]+)?\)')
    foreach ($m in $matches) {
        $target = $m.Groups[1].Value.Trim()
        if ($target -match "^(https?:|mailto:|file:)") { continue }
        $linkCount++
        $resolved = Join-Path $f.DirectoryName ($target -replace '/', '\')
        if (-not (Test-Path $resolved)) {
            $relSrc = $f.FullName.Substring($repoRoot.Length + 1)
            $failures.Add("Broken link in ${relSrc}: ($target)")
            Write-Host "  [FAIL] ${relSrc} -> $target" -ForegroundColor Red
        }
    }
}
Write-Host "  [OK] Verified $linkCount relative Markdown links." -ForegroundColor Green

# 5. Sensitive / personal path leak scan
Write-Host "`n[5/6] Scanning for leaked personal paths or account IDs..." -ForegroundColor Yellow
$leakPatterns = @("C:\\Users\\ADMIN", "D0E8209F77C8CF37AD8BF550E51FF075", "69F887FFAC9982BC12F97459A026D5CF")
$allFiles = Get-ChildItem $repoRoot -Recurse -File | Where-Object { $_.Name -ne "qa_verify_repo.ps1" }
$leaksFound = 0
foreach ($pat in $leakPatterns) {
    $hits = $allFiles | Select-String -Pattern $pat -ErrorAction SilentlyContinue
    foreach ($h in $hits) {
        $leaksFound++
        $failures.Add("Leaked pattern '$pat' in $($h.Path):$($h.LineNumber)")
        Write-Host "  [FAIL] Leak in $($h.Path):$($h.LineNumber)" -ForegroundColor Red
    }
}
if ($leaksFound -eq 0) { Write-Host "  [OK] Zero personal paths or account IDs leaked." -ForegroundColor Green }

# 6. MQL5 compile check (0 errors, 0 warnings)
Write-Host "`n[6/6] Checking MQL5 compilation (0 errors, 0 warnings)..." -ForegroundColor Yellow
if ($SkipMqlCompile) {
    Write-Host "  [SKIP] -SkipMqlCompile specified." -ForegroundColor DarkYellow
} else {
    $mt5Dir = $null
    foreach ($cand in @("C:\Program Files\MetaTrader 5", "C:\MT5-Dev")) {
        if (Test-Path (Join-Path $cand "MetaEditor64.exe")) { $mt5Dir = $cand; break }
    }
    if (-not $mt5Dir) {
        Write-Host "  [SKIP] MetaEditor64.exe not found on this machine." -ForegroundColor DarkYellow
    } else {
        $compileScript = Join-Path $repoRoot "scripts\compile_ea.ps1"
        $mq5Files = Get-ChildItem $repoRoot -Recurse -Filter "*.mq5"
        foreach ($mq in $mq5Files) {
            & $compileScript -Mt5Dir $mt5Dir -SourceFile $mq.FullName -FailOnWarnings | Out-Null
            $rc = $LASTEXITCODE
            $ex5 = [System.IO.Path]::ChangeExtension($mq.FullName, ".ex5")
            $log = [System.IO.Path]::ChangeExtension($mq.FullName, ".log")
            Remove-Item $ex5, $log -Force -ErrorAction SilentlyContinue
            $relMq = $mq.FullName.Substring($repoRoot.Length + 1)
            if ($rc -ne 0) {
                $failures.Add("MQL5 compile failed (exit=$rc): $relMq")
                Write-Host "  [FAIL] $relMq" -ForegroundColor Red
            } else {
                Write-Host "  [OK] $relMq (0 errors, 0 warnings)" -ForegroundColor Green
            }
        }
    }
}

Write-Host "`n=== QA Summary ===" -ForegroundColor Cyan
if ($failures.Count -eq 0) {
    Write-Host "[PASS] ALL QA GATES PASSED - Repository is ready to publish!" -ForegroundColor Green
    exit 0
} else {
    Write-Host "[FAIL] $($failures.Count) QA failure(s):" -ForegroundColor Red
    foreach ($fail in $failures) { Write-Host "  - $fail" -ForegroundColor Red }
    exit 1
}
