@echo off
echo Starting Windows PE on the Vita Pro.
wpeinit
rem A card in the second slot can have a WINPE volume too. One that is deployed
rem already (its bootaa64.efi is bootaa64.winpe now) must not be taken for this one.
set "MEDIA="
set "DEPLOYED="
for %%d in (C D E F G H I J K L M N O P Q R T U V Y Z) do if exist "%%d:\VITAPE.TAG" if exist "%%d:\deploy-vita-sd.cmd" (
    if exist "%%d:\EFI\Boot\bootaa64.efi" (
        if not defined MEDIA set "MEDIA=%%d:"
    ) else (
        if not defined DEPLOYED set "DEPLOYED=%%d:"
    )
)
if not defined MEDIA set "MEDIA=%DEPLOYED%"
if defined MEDIA (
    call "%MEDIA%\deploy-vita-sd.cmd"
    goto :eof
)
echo Vita Pro deployment media was not found. No deployment started.
