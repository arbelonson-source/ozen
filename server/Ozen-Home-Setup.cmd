@echo off
setlocal DisableDelayedExpansion
net session >nul 2>&1
if errorlevel 1 (
    set "OZEN_SETUP_PATH=%~f0"
    powershell -NoProfile -Command "try { Start-Process -Verb RunAs -FilePath $env:OZEN_SETUP_PATH -ErrorAction Stop } catch { exit 1 }"
    if errorlevel 1 (
        echo Ozen needs administrator permission to set up. Check that the file came from Ozen's release page before trying again.
        pause
    )
    exit /b
)
echo Ozen: setting up this computer to write captions for the phone. Please wait...
rem The release workflow fills in these two lines in the published copy (scripts/stamp-home-setup.sh).
rem Left empty here, the newest release is fetched without a check.
set "OZEN_RELEASE_TAG="
set "OZEN_ZIP_SHA256="
set "OZEN_LOG=%USERPROFILE%\Ozen\setup.log"
if defined OZEN_SETUP_LOG set "OZEN_LOG=%OZEN_SETUP_LOG%"
echo Everything is also saved in "%OZEN_LOG%"
echo.
echo Downloading the setup files...
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop';" ^
  "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12;" ^
  "$ProgressPreference='SilentlyContinue';" ^
  "$log=if ($env:OZEN_SETUP_LOG) { $env:OZEN_SETUP_LOG } else { Join-Path $env:USERPROFILE 'Ozen\setup.log' }; New-Item -Force -ItemType Directory (Split-Path -Parent $log) | Out-Null;" ^
  "$d=Join-Path $env:ProgramFiles ('Ozen-Setup-' + [guid]::NewGuid());" ^
  "try {" ^
  "New-Item -ItemType Directory $d | Out-Null;" ^
  "$z=Join-Path $d 'server.zip';" ^
  "$tag=$env:OZEN_RELEASE_TAG; $want=$env:OZEN_ZIP_SHA256;" ^
  "$url='https://github.com/arbelonson-source/ozen/releases/latest/download/ozen-home-server.zip'; if ($tag) { $url='https://github.com/arbelonson-source/ozen/releases/download/' + $tag + '/ozen-home-server.zip' };" ^
  "if ($env:GITHUB_ACTIONS -eq 'true' -and $env:OZEN_TEST_ZIP) { Copy-Item $env:OZEN_TEST_ZIP $z } else { Invoke-WebRequest -UseBasicParsing $url -OutFile $z };" ^
  "if ($want -and (Get-FileHash -Algorithm SHA256 $z).Hash -ne $want) { Remove-Item -Force $z; throw 'The setup files that were downloaded are not the ones published for this version, so they were not used. Please run this file again. If it keeps happening, tell whoever gave you Ozen.' };" ^
  "Expand-Archive $z $d;" ^
  "} catch { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue; Add-Content $log ('Could not download the setup files: ' + $_.Exception.Message); throw };" ^
  "try { & (Join-Path $d 'setup-windows.ps1'); exit $LASTEXITCODE } finally { Remove-Item -LiteralPath $d -Recurse -Force }"
if errorlevel 1 (
    echo.
    echo Setting up did not finish. Please send the file "%OZEN_LOG%"
    echo to whoever gave you Ozen. A photo of this window helps too.
    pause
)
