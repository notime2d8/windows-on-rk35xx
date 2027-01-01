@echo off
setlocal
rem Vita Pro display package staging for the Windows 11 Pro deployment card.
rem Based on the Upright image's script. The WinPE phase only extracts the
rem package: loading Mali into WinPE is opt-in (winpe-mali.tag at the root of
rem WINPE), because the first Pro deployment's WinPE stopped about 30 minutes
rem after loading the ci Mali driver there (rotation had returned 2).
set "MEDIA=%~1"
set "PHASE=%~2"
set "LOG=%MEDIA%\VitaDisplay.log"
set "DISPLAY=W:\VitaScratch\VitaDisplay"
set "MALI=%DISPLAY%\maliwddm\maliwddm.inf"
rem Written when the package is unpacked completely: a power cut can leave half of it.
set "UNPACKED=%DISPLAY%\unpacked.tag"

rem norotate.tag (root of WINPE) leaves out the rotation only: the graphics
rem package is still extracted and put in place.
if not exist W:\VITAWINDOWS.tag exit /b 0
if /i "%PHASE%"=="WinPE" goto pe
if /i "%PHASE%"=="Windows" goto windows
exit /b 0

:pe
call :extract || exit /b 0
if exist "%MEDIA%\norotate.tag" exit /b 0
if not exist "%MEDIA%\winpe-mali.tag" (
    echo Mali stays unloaded in WinPE; winpe-mali.tag opts in. >> "%LOG%"
    exit /b 0
)
start "" /wait "%DISPLAY%\VitaRotate.exe" /trust-pe
echo WinPE test signer import returned %errorlevel%. >> "%LOG%"
echo Loading the Vita Pro display driver. >> "%LOG%"
drvload "%MALI%" >> "%LOG%" 2>&1
echo drvload returned %errorlevel%. >> "%LOG%"
start "" /wait "%DISPLAY%\VitaRotate.exe" /once
echo WinPE rotation returned %errorlevel%. >> "%LOG%"
exit /b 0

:windows
rem A resumed deployment can find the package missing.
if not exist "%UNPACKED%" call :extract
if not exist "%UNPACKED%" (
    echo The graphics package is missing after extraction. >> "%LOG%"
    exit /b 1
)
set "BAD="
rem Mali is kept out of the Windows driver store unless setup-mali.tag is at
rem the root of WINPE. With the driver in the store, Windows installs it at
rem "getting devices ready" and starts it over the running basic display:
rem HDMI went blank there on the spare card, and with Mali running every
rem page of the first-run setup (region, keyboard, network) timed out
rem (November 29). A Start=4 written to the offline registry does not help:
rem the service key does not exist until that install, which writes Start=3.
rem The package goes to C:\VitaTools\Mali, and Enable-VitaMali.cmd installs
rem it at the desktop.
if exist "%MEDIA%\setup-mali.tag" goto stagemali
echo Mali kept out of the driver store; package copied to W:\VitaTools\Mali. >> "%LOG%"
echo [%TIME:~0,8%]   Mali stays off until Enable-VitaMali.cmd at the desktop
xcopy /e /i /y "%DISPLAY%\maliwddm" W:\VitaTools\Mali >> "%LOG%" 2>&1 || set "BAD=1"
goto tools

:stagemali
echo Staging the Vita Pro graphics driver in Windows. >> "%LOG%"
echo [%TIME:~0,8%]   maliwddm
dism /English /ScratchDir:W:\VitaScratch /Image:W:\ /Add-Driver /Driver:"%MALI%" /ForceUnsigned >> "%LOG%" 2>&1
set "RC=%errorlevel%"
echo Graphics staging returned %RC%. >> "%LOG%"
if not "%RC%"=="0" set "BAD=1"

:tools
rem The return value goes to deploy-vita-sd.cmd, which shows a warning.
if exist "%MEDIA%\norotate.tag" goto finish
copy /y "%DISPLAY%\VitaRotate.exe" W:\Windows\System32\VitaRotate.exe >> "%LOG%" 2>&1 || set "BAD=1"
copy /y "%DISPLAY%\VitaSetupDisplay.cmd" W:\Windows\System32\VitaSetupDisplay.cmd >> "%LOG%" 2>&1 || set "BAD=1"
:finish
if defined BAD exit /b 1
exit /b 0

:extract
if not exist "%DISPLAY%\" mkdir "%DISPLAY%"
echo Extracting the Vita Pro display package. >> "%LOG%"
echo [%TIME:~0,8%]   Extracting the graphics package
dism /English /ScratchDir:W:\VitaScratch /Apply-Image /ImageFile:"%MEDIA%\VitaDisplay\Graphics.wim" /Index:1 /ApplyDir:"%DISPLAY%" >> "%LOG%" 2>&1 || exit /b 1
> "%UNPACKED%" echo Unpacked
exit /b 0
