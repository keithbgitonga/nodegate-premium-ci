#Requires -RunAsAdministrator
<#
  NodeGate Premium for Windows - Phase 2.5 automated validation (no Android tablet required)

  Uses the bundled mock TLS hub + mock SOCKS5 server to exercise the real Windows agent:
  pairing, sealed assignment, DPAPI storage, ProxiFyre config/service control, egress check
  and live exit switching.

  Run from an elevated PowerShell in the RDP session:
      Set-ExecutionPolicy -Scope Process Bypass -Force
      .\Run-Phase25-Tests.ps1
#>
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$work = Join-Path $env:ProgramData "NodeGatePremiumTest"
$mockDir = Join-Path $work "mock"
$agentHome = Join-Path $work "agentdata"
$resultsDir = Join-Path $work "results"
$failures = New-Object System.Collections.Generic.List[string]
$notes = New-Object System.Collections.Generic.List[string]

function Step($msg) { Write-Host "`n=== $msg ===" -ForegroundColor Cyan }
function Fail($msg) { $script:failures.Add($msg) | Out-Null; Write-Host "FAIL: $msg" -ForegroundColor Red }
function Ok($msg) { Write-Host "OK: $msg" -ForegroundColor Green }
function Wait-Http($url, $timeoutSec = 30) {
    $end = (Get-Date).AddSeconds($timeoutSec)
    while ((Get-Date) -lt $end) {
        try { return Invoke-RestMethod -Uri $url -TimeoutSec 3 } catch { Start-Sleep -Milliseconds 500 }
    }
    return $null
}

Step "Preparation"
New-Item -ItemType Directory -Force -Path $work, $mockDir, $agentHome, $resultsDir | Out-Null
Copy-Item (Join-Path $here "NodeGatePremiumAgent.exe") (Join-Path $work "NodeGatePremiumAgent.exe") -Force
Copy-Item (Join-Path $here "mockhub.exe") (Join-Path $work "mockhub.exe") -Force

$proxiExe = Join-Path $env:ProgramFiles "ProxiFyre\ProxiFyre.exe"
if (-not (Test-Path $proxiExe)) {
    $engineSetup = Join-Path $here "ProxiFyre-2.7.0-win-x64-setup.exe"
    if (Test-Path $engineSetup) {
        Step "Installing routing engine silently (needs internet for prerequisites)"
        $p = Start-Process -FilePath $engineSetup -ArgumentList "/quiet","/norestart" -Wait -PassThru
        if ($p.ExitCode -ne 0) { Fail "ProxiFyre setup exit code $($p.ExitCode)" }
    } else {
        Fail "ProxiFyre is not installed and the bundled setup is missing"
    }
}
$engineConfig = Join-Path $env:ProgramFiles "ProxiFyre\app-config.json"

Step "Starting mock hub + SOCKS (TLS hub 127.0.0.1:53955, control 127.0.0.1:53957)"
$mock = Start-Process -FilePath (Join-Path $work "mockhub.exe") `
    -ArgumentList @("-mode","both","-dir",$mockDir,"-code","123456","-socks","127.0.0.1:11080","-control","127.0.0.1:53957") `
    -WorkingDirectory $mockDir -PassThru -WindowStyle Hidden
$metaPath = Join-Path $mockDir "mockhub.json"
$meta = $null
for ($i=0; $i -lt 40; $i++) { if (Test-Path $metaPath) { $meta = Get-Content $metaPath -Raw | ConvertFrom-Json; break }; Start-Sleep -Milliseconds 250 }
if (-not $meta) { Fail "mock hub did not start"; Stop-Process -Id $mock.Id -Force -ErrorAction SilentlyContinue; exit 1 }
Ok "mock hub fingerprint $($meta.fingerprint)"

Step "Starting Windows agent (headless)"
$env:NODEGATE_PREMIUM_HOME = $agentHome
$agent = Start-Process -FilePath (Join-Path $work "NodeGatePremiumAgent.exe") `
    -ArgumentList @("--no-browser","--no-tray","--addr","127.0.0.1:53956") -PassThru -WindowStyle Hidden
$ui = Wait-Http "http://127.0.0.1:53956/api/status" 30
if (-not $ui) { Fail "agent UI did not start"; Stop-Process -Id $mock.Id -Force -ErrorAction SilentlyContinue; exit 1 }

Step "Pairing with mock hub (pinned TLS + 6-digit code)"
$check = Invoke-RestMethod "http://127.0.0.1:53956/api/check?ip=127.0.0.1&port=53955"
if (-not $check.ok) { Fail "hub check failed: $($check.error)" }
elseif (-not $check.matches) { Fail "TLS fingerprint match failed" }
else { Ok "TLS fingerprint verified" }
$pairBody = @{ ip="127.0.0.1"; port=53955; code="123456"; fingerprint=$check.fingerprint; name="WINDOWS-VM-TEST" } | ConvertTo-Json
$pair = Invoke-RestMethod "http://127.0.0.1:53956/api/pair" -Method Post -ContentType "application/json" -Body $pairBody
if ($pair.ok) { Ok "paired as $($pair.clientId)" } else { Fail "pairing failed: $($pair.error)" }

Step "Waiting for assignment + engine apply"
Start-Sleep -Seconds 12
$status = (Invoke-RestMethod "http://127.0.0.1:53956/api/status").status
if (-not $status.paired) { Fail "agent reports unpaired" }
if ($status.lastError) { Fail "agent lastError: $($status.lastError)" }
if ($status.exitName -ne "Test-Exit") { Fail "expected Test-Exit, got '$($status.exitName)'" } else { Ok "assignment applied: Test-Exit" }
if ($status.observedIp -match '^\d+\.\d+\.\d+\.\d+$') { Ok "egress observed IP $($status.observedIp)" } else { Fail "no observed exit IP (egress check failed)" }
try {
    $directIp = (Invoke-RestMethod -Uri "https://api.ipify.org" -TimeoutSec 15).Trim()
    if ($status.observedIp -eq $directIp) { Ok "observed IP matches VM public IP ($directIp)" } else { Fail "observed IP $($status.observedIp) != VM public IP $directIp" }
} catch { $notes.Add("Could not compare public IP: $($_.Exception.Message)") | Out-Null }

Step "Verifying ProxiFyre configuration + service"
if (Test-Path $engineConfig) {
    $cfg = Get-Content $engineConfig -Raw
    if ($cfg -match '127\.0\.0\.1:11080') { Ok "engine rule uses mock SOCKS endpoint" } else { Fail "engine config does not reference 127.0.0.1:11080" }
    if ($cfg -match 'mstsc' -and $cfg -match 'msrdc') { Ok "engine rule targets mstsc/msrdc" } else { Fail "engine rule missing mstsc/msrdc" }
    if ($cfg -match '"username"') { Fail "unexpected username field without auth" } else { Ok "no credentials in engine config" }
    Copy-Item $engineConfig (Join-Path $resultsDir "app-config.json") -Force
} else { Fail "engine config not found at $engineConfig" }
$svc = Get-Service ProxiFyreService -ErrorAction SilentlyContinue
if ($svc) {
    if ($svc.Status -eq "Running") { Ok "ProxiFyreService running" } else { Fail "ProxiFyreService status $($svc.Status)" }
} else { Fail "ProxiFyreService not installed" }

Step "Verifying DPAPI-protected agent store"
$store = Join-Path $agentHome "agent.bin"
if (Test-Path $store) {
    $raw = Get-Content $store -Raw
    if ($raw -match 'keyB64|"token"|hubIp|clientId') { Fail "agent.bin contains plaintext fields" } else { Ok "agent.bin is not plaintext JSON" }
    if ($raw.Length -gt 100) { Ok "agent.bin present ($($raw.Length) base64 chars)" } else { Fail "agent.bin unexpectedly small" }
} else { Fail "agent.bin missing" }

Step "Live exit switch: Test-Exit -> direct -> Test-Exit"
try {
    Invoke-RestMethod "http://127.0.0.1:53957/control/exit?name=direct" | Out-Null
    Start-Sleep -Seconds 9
    $s2 = (Invoke-RestMethod "http://127.0.0.1:53956/api/status").status
    if ($s2.exitName -eq "direct") { Ok "agent applied direct" } else { Fail "direct not applied (got $($s2.exitName))" }
    $svc2 = Get-Service ProxiFyreService -ErrorAction SilentlyContinue
    if (-not $svc2 -or $svc2.Status -ne "Running") { Ok "engine service stopped for direct" } else { Fail "engine service still running for direct" }
    Invoke-RestMethod "http://127.0.0.1:53957/control/exit?name=Test-Exit" | Out-Null
    Start-Sleep -Seconds 12
    $s3 = (Invoke-RestMethod "http://127.0.0.1:53956/api/status").status
    if ($s3.exitName -eq "Test-Exit") { Ok "agent re-applied Test-Exit" } else { Fail "Test-Exit not re-applied (got $($s3.exitName))" }
    $svc3 = Get-Service ProxiFyreService -ErrorAction SilentlyContinue
    if ($svc3.Status -eq "Running") { Ok "engine service running again" } else { Fail "engine service not running after re-apply ($($svc3.Status))" }
} catch { Fail "exit switch test failed: $($_.Exception.Message)" }

Step "Collecting logs"
Get-Content (Join-Path $agentHome "agent.log") -ErrorAction SilentlyContinue | Set-Content (Join-Path $resultsDir "agent.log")
Get-Content (Join-Path $mockDir "mockhub.log") -ErrorAction SilentlyContinue | Set-Content (Join-Path $resultsDir "mockhub.log")
$svcOut = & sc.exe query ProxiFyreService 2>&1 | Out-String
$svcOut | Set-Content (Join-Path $resultsDir "service.txt")
$results = [ordered]@{
    timestamp = (Get-Date).ToString("o")
    machine = $env:COMPUTERNAME
    os = (Get-CimInstance Win32_OperatingSystem).Caption
    engineInstalled = (Test-Path $proxiExe)
    paired = $status.paired
    exitName = $status.exitName
    observedIp = $status.observedIp
    dpapiStore = (Test-Path $store)
    failures = @($failures)
    notes = @($notes)
}
$results | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $resultsDir "phase25-results.json")

Step "Cleanup"
Stop-Process -Id $agent.Id -Force -ErrorAction SilentlyContinue
Stop-Process -Id $mock.Id -Force -ErrorAction SilentlyContinue
$env:NODEGATE_PREMIUM_HOME = $null

Write-Host ""
if ($failures.Count -eq 0) {
    Write-Host "PHASE 2.5 AUTOMATED CHECKS: PASS" -ForegroundColor Green
} else {
    Write-Host "PHASE 2.5 AUTOMATED CHECKS: $($failures.Count) FAILURE(S)" -ForegroundColor Red
    $failures | ForEach-Object { Write-Host " - $_" -ForegroundColor Red }
}
Write-Host "Results folder: $resultsDir"
Write-Host "Manual checks still needed: installer UI, tray icon/menu, Open UI, Quit."
if ($failures.Count -gt 0) { exit 1 } else { exit 0 }
