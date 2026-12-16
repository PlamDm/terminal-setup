@echo off
setlocal

set /p "TARGET_USER=Windows account (DOMAIN\username or .\username): "
if not defined TARGET_USER (
    echo No account was entered.
    exit /b 1
)

for %%I in ("%~dp0..\..") do set "SCRIPT_ROOT=%%~fI"
set "VS_CODE_DIR=%SCRIPT_ROOT%\bin\vs_code"
if not exist "%VS_CODE_DIR%\Code.exe" set "VS_CODE_DIR=%SCRIPT_ROOT%\output\bin\vs_code"
if not exist "%VS_CODE_DIR%\Code.exe" (
    echo VS Code was not found. Run the terminal-setup installer first.
    exit /b 1
)

set "CODE_EXE=%VS_CODE_DIR%\Code.exe"
set "WORKSPACE=%VS_CODE_DIR%\."

echo.
echo Windows will prompt for the password for "%TARGET_USER%".
runas /user:"%TARGET_USER%" "\"%CODE_EXE%\" --locale=en --new-window \"%WORKSPACE%\""
if errorlevel 1 (
    echo VS Code could not be started. Check the account and password, then try again.
    exit /b 1
)

endlocal
