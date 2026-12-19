@echo off
setlocal
cd /d "%~dp0\.."

if not exist ".venv\Scripts\python.exe" (
    echo [ERR] Virtual environment not found. Run windows\install_windows.bat first.
    exit /b 1
)

if not defined PORT_BRAIN set PORT_BRAIN=8790
echo ==> Starting MiniSkydive Brain on http://127.0.0.1:%PORT_BRAIN% ...
".venv\Scripts\python.exe" -c "import json,sys,urllib.request; d=json.load(urllib.request.urlopen('http://127.0.0.1:%PORT_BRAIN%/health',timeout=2)); sys.exit(0 if d.get('runtime_id')=='mini-skydive-hatimwen' else 2)" >nul 2>nul
if not errorlevel 1 goto engine_ready
if errorlevel 2 (
    echo [ERR] Port %PORT_BRAIN% is serving a different runtime. Choose a different PORT_BRAIN.
    exit /b 1
)
start "MiniSkydive-Brain" /min ".venv\Scripts\python.exe" -m skydive_agent.cli serve --config config.toml --target windows --live --port %PORT_BRAIN%
timeout /t 2 /nobreak >nul
:engine_ready
echo ==> Launching MiniSkydive Windows Floating Companion...
".venv\Scripts\python.exe" windows\miniskydive_win.py --url ws://127.0.0.1:%PORT_BRAIN%/v1/session
