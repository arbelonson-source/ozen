@echo off
net session >nul 2>&1
if errorlevel 1 (
    powershell -NoProfile -Command "try { Start-Process -Verb RunAs -FilePath '%~f0' } catch { exit 1 }"
    if errorlevel 1 (
        echo Ozen needs Windows' permission to set up. Run this file again and click Yes when Windows asks.
        pause
    )
    exit /b
)
echo Ozen: setting up this computer to write captions for the phone. Please wait...
set "OZEN_LOG=%USERPROFILE%\Ozen\setup.log"
if defined OZEN_SETUP_LOG set "OZEN_LOG=%OZEN_SETUP_LOG%"
echo Everything is also saved in %OZEN_LOG%
echo.
echo Downloading the setup files...
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop';" ^
  "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12;" ^
  "$ProgressPreference='SilentlyContinue';" ^
  "$log=if ($env:OZEN_SETUP_LOG) { $env:OZEN_SETUP_LOG } else { Join-Path $env:USERPROFILE 'Ozen\setup.log' }; New-Item -Force -ItemType Directory (Split-Path -Parent $log) | Out-Null;" ^
  "$d=Join-Path $env:TEMP 'ozen-setup';" ^
  "try {" ^
  "Remove-Item -Recurse -Force $d -ErrorAction SilentlyContinue; New-Item -ItemType Directory $d | Out-Null;" ^
  "$z=Join-Path $d 'server.zip';" ^
  "Invoke-WebRequest -UseBasicParsing 'https://github.com/arbelonson-source/ozen/releases/latest/download/ozen-home-server.zip' -OutFile $z;" ^
  "Expand-Archive $z $d;" ^
  "} catch { Add-Content $log ('Could not download the setup files: ' + $_.Exception.Message); throw };" ^
  "& (Join-Path $d 'setup-windows.ps1')"
if errorlevel 1 (
    echo.
    echo Setting up did not finish. Please send the file %OZEN_LOG%
    echo to whoever gave you Ozen. A photo of this window helps too.
    pause
)
