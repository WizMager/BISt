@echo off
python -B "%~dp0Companion\updater.py" --enable
if errorlevel 1 pause
