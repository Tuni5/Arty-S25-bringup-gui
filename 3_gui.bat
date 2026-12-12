@echo off
rem Startet die GUI. Beim ersten Mal wird pyserial installiert.
cd /d "%~dp0gui"
python -c "import serial" 2>nul || python -m pip install pyserial
python arty_gui.py %*
if errorlevel 1 pause
