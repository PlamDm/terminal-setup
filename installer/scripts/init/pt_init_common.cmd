@echo off
setlocal
if not defined REPO_INIT_PYTHON if defined PYTHONHOME if exist "%PYTHONHOME%\python.exe" set "REPO_INIT_PYTHON=%PYTHONHOME%\python.exe"
set "PYTHONHOME="
set "PYTHONPATH="
where python.exe >nul 2>nul
if not errorlevel 1 goto use-python
where py.exe >nul 2>nul
if not errorlevel 1 goto use-py
echo repo-init-common: Python 3 was not found on PATH. 1>&2
exit /b 127

:use-python
python "%~dp0pt_init_common.py" %*
goto finish

:use-py
py -3 "%~dp0pt_init_common.py" %*

:finish
exit /b %errorlevel%
