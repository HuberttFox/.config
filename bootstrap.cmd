@echo off
rem Root entry point for Windows cmd / Explorer / PowerShell.
rem Dispatches to the Windows bootstrap with PowerShell 7 preferred.
setlocal
set "ROOT=%~dp0"
set "PSHOST="
where pwsh.exe >nul 2>nul
if not errorlevel 1 set "PSHOST=pwsh.exe"
if not defined PSHOST (
  where powershell.exe >nul 2>nul
  if not errorlevel 1 set "PSHOST=powershell.exe"
)
if not defined PSHOST (
  echo PowerShell 5.1 or PowerShell 7 is required for the Windows bootstrap. 1>&2
  exit /b 127
)
"%PSHOST%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%windows-bootstrap\install.ps1" %*
exit /b %ERRORLEVEL%
