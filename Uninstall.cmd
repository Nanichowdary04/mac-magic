@echo off & title Mac Magic
set "HERE=%~dp0"
rem (goto) ends this file first, because the uninstaller deletes it.
(goto) 2>nul & cd /d "%USERPROFILE%" & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ($env:HERE + 'install.ps1') -Uninstall" & if not defined MACMAGIC_QUIET pause
