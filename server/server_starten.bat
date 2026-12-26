@echo off
title Fuchsbau Messenger - Testserver
cd /d "%~dp0"
if exist .venv\Scripts\python.exe goto pakete
echo Erster Start: Python-Umgebung wird eingerichtet ...
py -3 -m venv .venv 2>nul || python -m venv .venv
if not exist .venv\Scripts\python.exe goto fehler
:pakete
.venv\Scripts\python.exe -m pip install -q --disable-pip-version-check -r requirements.txt
if errorlevel 1 goto fehler
.venv\Scripts\python.exe messenger_server.py
goto ende
:fehler
echo.
echo Einrichtung fehlgeschlagen, siehe Meldungen oben. Ist Python installiert?
:ende
pause
