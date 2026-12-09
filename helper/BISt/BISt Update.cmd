@echo off
python -B "%~dp0Companion\updater.py" --once
if errorlevel 1 pause
