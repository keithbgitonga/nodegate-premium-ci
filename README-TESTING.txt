NodeGate Premium for Windows - Phase 2.5 validation bundle
===========================================================

Contents
  NodeGatePremiumAgent.exe            NodeGate agent (tray + local UI; console hidden)
  mockhub.exe                         local TLS mock hub + SOCKS5 server for testing
  Install-NodeGatePremiumAgent.ps1    installer (agent + bundled engine + shortcuts)
  Start-NodeGatePremium.cmd           elevating launcher used by shortcuts
  Run-Phase25-Tests.ps1               automated validation (no Android tablet needed)
  ProxiFyre-2.7.0-win-x64-setup.exe   official routing engine setup
  hashes.sha256                       integrity hashes

Requirements: Windows 10/11 x64 (or Windows Server 2022 Desktop Experience), administrator,
internet access (engine prerequisites + mock egress check).

Automated test (validates pairing, sealed assignment, DPAPI, engine config/service, egress,
live exit switching without the tablet):
  1. RDP into the Windows VM.
  2. Copy this folder to the VM.
  3. Open an elevated PowerShell in this folder.
  4. Set-ExecutionPolicy -Scope Process Bypass -Force
  5. .\Run-Phase25-Tests.ps1
  6. Expect: PHASE 2.5 AUTOMATED CHECKS: PASS
     Results: %ProgramData%\NodeGatePremiumTest\results\

Manual checks (needed for installer/tray/UX):
  A. Installer: run Install-NodeGatePremiumAgent.ps1 as administrator.
     - engine installs silently
     - NodeGate Premium shortcuts appear on desktop and Start menu
     - Apps & Features entry present
  B. Tray: launch NodeGate Premium from the desktop, approve UAC.
     - shield/notification-area icon appears
     - right-click: Open NodeGate Premium / Reconnect / Quit
     - Open opens http://127.0.0.1:53956 in the browser
     - Quit removes the icon and exits the process
  C. Real tablet pair (optional, needs the tablet reachable):
     - uninstall test state (%ProgramData%\NodeGatePremium, %ProgramData%\NodeGatePremiumTest)
     - on the tablet: Premium -> Clients -> Pair a client
     - open the tray agent, enter hub address + code + verify TLS fingerprint
     - confirm the Windows client appears ONLINE on the tablet and the exit applies
  D. Real RDP egress (optional): configure a real SOCKS exit, connect mstsc to a test RDP
     host reachable through that exit and verify the RDP server sees the exit IP.

Notes
  - The agent stores its token + key encrypted with Windows DPAPI in
    %ProgramData%\NodeGatePremium\agent.bin.
  - Run-Phase25-Tests.ps1 uses localhost only; no inbound firewall ports are required.
  - The mock hub pairs only with code 123456 and listens on 127.0.0.1.
