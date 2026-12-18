@echo off
set "SRC=%~dp0"
if "%SRC:~-1%"=="\" set "SRC=%SRC:~0,-1%"

if exist "%SystemRoot%\Sysnative\dism.exe" (
  set "DISM=%SystemRoot%\Sysnative\dism.exe"
) else (
  set "DISM=%SystemRoot%\System32\dism.exe"
)
"%DISM%" /Online /Enable-Feature /FeatureName:NetFx3 /All /LimitAccess /Source:"%SRC%" /NoRestart
exit /b %ERRORLEVEL%