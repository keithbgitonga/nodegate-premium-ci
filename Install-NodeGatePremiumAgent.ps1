#Requires -RunAsAdministrator
<#
  NodeGate Premium for Windows - Phase 2 agent installer
  Installs the routing engine (ProxiFyre, if bundled) and the NodeGate Premium agent.
  The agent is a single EXE; it hosts its UI on http://127.0.0.1:53956 and manages
  the engine configuration + ProxiFyreService automatically after pairing.
#>
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$dest = Join-Path $env:ProgramFiles "NodeGatePremium"
New-Item -ItemType Directory -Force -Path $dest | Out-Null

Write-Host "NodeGate Premium agent installer"
Write-Host "Install directory: $dest"

# 1) Routing engine (bundled official setup; skipped when already installed)
$engineSetup = Join-Path $here "ProxiFyre-2.7.0-win-x64-setup.exe"
if ((Test-Path $engineSetup) -and -not (Test-Path (Join-Path $env:ProgramFiles "ProxiFyre\ProxiFyre.exe"))) {
    Write-Host "Installing routing engine (silent)..."
    $p = Start-Process -FilePath $engineSetup -ArgumentList "/quiet","/norestart" -Wait -PassThru
    if ($p.ExitCode -ne 0) { Write-Warning "Engine setup returned $($p.ExitCode) - install it manually if needed." }
}

# 2) Agent itself
$agent = Join-Path $here "NodeGatePremiumAgent.exe"
if (-not (Test-Path $agent)) { throw "NodeGatePremiumAgent.exe not found next to this script." }
Copy-Item $agent (Join-Path $dest "NodeGatePremiumAgent.exe") -Force

# 3) Elevating launcher + shortcuts
$cmd = Join-Path $dest "Start-NodeGatePremium.cmd"
@"
@echo off
powershell -NoProfile -Command "Start-Process -FilePath '$dest\NodeGatePremiumAgent.exe' -Verb RunAs"
"@ | Set-Content -Encoding ASCII $cmd

$ws = New-Object -ComObject WScript.Shell
$start = Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs\NodeGate Premium.lnk"
$desk  = Join-Path $env:PUBLIC "Desktop\NodeGate Premium.lnk"
foreach ($lnkPath in @($start,$desk)) {
    $lnk = $ws.CreateShortcut($lnkPath)
    $lnk.TargetPath = $cmd
    $lnk.WorkingDirectory = $dest
    $lnk.Description = "NodeGate Premium - linked exits and Remote Desktop"
    $lnk.Save()
}

# 4) Hide the engine's separate console shortcuts: the NodeGate agent owns configuration now.
foreach ($p in @(
    (Join-Path $env:PUBLIC "Desktop\ProxiFyre.lnk"),
    (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs\ProxiFyre.lnk")
)) { if (Test-Path $p) { Remove-Item $p -Force -ErrorAction SilentlyContinue } }

Write-Host ""
Write-Host "Installed."
Write-Host "1. Open 'NodeGate Premium' from the desktop (approve the admin prompt)."
Write-Host "2. On the tablet: NodeGate Premium -> Clients -> Pair a client."
Write-Host "3. Enter the hub address and the 6-digit code in the agent window."
Write-Host "4. The exit is applied automatically; Remote Desktop then uses it."
