@echo off
powershell -NoProfile -Command "Start-Process -FilePath '%~dp0NodeGatePremiumAgent.exe' -Verb RunAs"
