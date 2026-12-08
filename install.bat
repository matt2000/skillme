@echo off
setlocal enabledelayedexpansion

set "SCRIPT_DIR=%~dp0"
set "DIST_BIN=%SCRIPT_DIR%dist\skillme.exe"
if not defined SKILLME_DIR (
    set "SKILLME_DIR=%USERPROFILE%\.skillme"
)

set "DO_SKILLS=0"
set "SKILLS_ARG="

:parse_args
if "%~1"=="" goto args_done
set "ARG=%~1"
if "%ARG%"=="--skills" (
    set "DO_SKILLS=1"
    set "SKILLS_ARG="
    shift
    goto parse_args
)
if "%ARG:~0,9%"=="--skills=" (
    set "DO_SKILLS=1"
    set "SKILLS_ARG=%ARG:~9%"
    if "!SKILLS_ARG!"=="" (
        echo Error: --skills= requires a URL or path argument. 1>&2
        exit /b 1
    )
    shift
    goto parse_args
)
if "%ARG%"=="-h" goto show_help
if "%ARG%"=="--help" goto show_help
echo Error: Unknown argument: %ARG% 1>&2
exit /b 1

:show_help
echo Usage: install.bat [--skills[=^<url^|path^>]]
exit /b 0

:args_done
if not exist "%DIST_BIN%" (
    echo Error: Built binary not found at %DIST_BIN%. Build with nim c -d:release -o:dist\skillme.exe src\skillme.nim first. 1>&2
    exit /b 1
)

set "INSTALLED_BIN="
echo ;%PATH%; | findstr /I /C:";%USERPROFILE%\bin;" >nul
if %errorlevel%==0 (
    if not exist "%USERPROFILE%\bin" mkdir "%USERPROFILE%\bin"
    copy /Y "%DIST_BIN%" "%USERPROFILE%\bin\skillme.exe" >nul
    set "INSTALLED_BIN=%USERPROFILE%\bin\skillme.exe"
    echo Installed skillme.exe to !INSTALLED_BIN!
    goto install_autocomplete
)

echo ;%PATH%; | findstr /I /C:";%USERPROFILE%\.bin;" >nul
if %errorlevel%==0 (
    if not exist "%USERPROFILE%\.bin" mkdir "%USERPROFILE%\.bin"
    copy /Y "%DIST_BIN%" "%USERPROFILE%\.bin\skillme.exe" >nul
    set "INSTALLED_BIN=%USERPROFILE%\.bin\skillme.exe"
    echo Installed skillme.exe to !INSTALLED_BIN!
    goto install_autocomplete
)

set "INSTALLED_BIN=%DIST_BIN%"
set "DIST_DIR=%SCRIPT_DIR%dist"
where powershell >nul 2>&1
if %errorlevel%==0 (
    powershell -NoProfile -Command "$d='%DIST_DIR%'; $p=[Environment]::GetEnvironmentVariable('Path','User'); if ($p -notlike ('*' + $d + '*')) { [Environment]::SetEnvironmentVariable('Path', ($p.TrimEnd(';') + ';' + $d), 'User'); Write-Host ('Added ' + $d + ' to User PATH') } else { Write-Host ($d + ' is already in User PATH') }"
) else (
    echo Warning: Could not update PATH automatically. Please add "%DIST_DIR%" to your PATH.
)

:install_autocomplete
where powershell >nul 2>&1
if %errorlevel%==0 (
    powershell -NoProfile -Command "$comp='%SCRIPT_DIR%autocomplete\skillme.ps1'; if ($PROFILE) { $dir=Split-Path -Parent $PROFILE; if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }; if (-not (Test-Path $PROFILE)) { New-Item -ItemType File -Path $PROFILE -Force | Out-Null }; $line=\". '$comp'\"; if (-not (Select-String -Path $PROFILE -SimpleMatch $comp -Quiet)) { Add-Content -Path $PROFILE -Value \"`n# skillme PowerShell completion`n$line\" }; Write-Host ('Configured PowerShell completion in ' + $PROFILE) } else { Write-Host 'Note: Could not detect PowerShell $PROFILE for autocomplete.' }"
) else (
    echo Note: Could not install autocomplete automatically. See "%SCRIPT_DIR%autocomplete\skillme.ps1".
)

if "%DO_SKILLS%"=="1" (
    if not exist "%SKILLME_DIR%" mkdir "%SKILLME_DIR%"
    set "DEST_INV=%SKILLME_DIR%\inventory.toml"
    if "%SKILLS_ARG%"=="" (
        copy /Y "%SCRIPT_DIR%inventory.toml" "!DEST_INV!" >nul
        echo Copied default inventory.toml to !DEST_INV!
    ) else if "%SKILLS_ARG:~0,7%"=="http://" (
        curl -fsSL "%SKILLS_ARG%" -o "!DEST_INV!"
        if errorlevel 1 exit /b 1
        echo Downloaded inventory to !DEST_INV!
    ) else if "%SKILLS_ARG:~0,8%"=="https://" (
        curl -fsSL "%SKILLS_ARG%" -o "!DEST_INV!"
        if errorlevel 1 exit /b 1
        echo Downloaded inventory to !DEST_INV!
    ) else if exist "%SKILLS_ARG%" (
        copy /Y "%SKILLS_ARG%" "!DEST_INV!" >nul
        echo Copied inventory to !DEST_INV!
    ) else (
        scp "%SKILLS_ARG%" "!DEST_INV!"
        if errorlevel 1 (
            echo Error: Failed to copy --skills source "%SKILLS_ARG%". 1>&2
            exit /b 1
        )
    )

    set "HARNESS_CSV="
    for /f "delims=" %%H in ('"%INSTALLED_BIN%" --list-harnesses --installed') do (
        if "!HARNESS_CSV!"=="" (
            set "HARNESS_CSV=%%H"
        ) else (
            set "HARNESS_CSV=!HARNESS_CSV!, %%H"
        )
    )

    if "!HARNESS_CSV!"=="" (
        echo No installed harnesses detected. Run 'skillme --now' later.
    ) else (
        set /p REPLY="Install inventory for {!HARNESS_CSV!} (Y/n): "
        if "!REPLY!"=="" set "REPLY=Y"
        if /I "!REPLY!"=="Y" (
            "%INSTALLED_BIN%" --now
        ) else if /I "!REPLY!"=="YES" (
            "%INSTALLED_BIN%" --now
        ) else (
            echo Skipped installing inventory. Run 'skillme --now' whenever you're ready.
        )
    )
)

endlocal
