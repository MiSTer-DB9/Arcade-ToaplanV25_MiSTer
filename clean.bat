@echo off
powershell -NoProfile -File "%~dp0tools\clean_quartus.ps1" %*
exit /b %errorlevel%
