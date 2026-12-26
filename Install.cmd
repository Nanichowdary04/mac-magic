@echo off
title Mac Magic
set "HERE=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { if (Test-Path -LiteralPath ($env:HERE + 'install.ps1')) { & ($env:HERE + 'install.ps1') } else { irm https://raw.githubusercontent.com/Nanichowdary04/mac-magic/main/install.ps1 | iex } } catch { Write-Host $_ -ForegroundColor Red; exit 1 }"
if not defined MACMAGIC_QUIET pause
