@echo off
setlocal
title Fuchsbau Messenger - auf den Server laden
cd /d "%~dp0server"
set "MERKEN=%~dp0..\fuchsbau_schluessel\server.txt"
set "PAKET=%TEMP%\fuchsbau-chat.tar"
if not exist updates\angaben.json (
  echo Zuerst neue_version.bat starten, damit es etwas zum Hochladen gibt.
  goto ende
)
if exist "%MERKEN%" (set /p ZIEL=& set /p ADRESSE=) < "%MERKEN%"
if defined ZIEL if defined ADRESSE goto los
echo Wie meldest du dich am Server an? Beispiel: fabian@203.0.113.7
set /p "ZIEL=SSH-Ziel: "
echo.
echo Unter welcher Adresse sollen die Apps ihn finden?
echo Beispiel: mein-messenger.duckdns.org
set /p "ADRESSE=Adresse: "
if not defined ZIEL goto ende
if not defined ADRESSE goto ende
if not exist "%~dp0..\fuchsbau_schluessel" mkdir "%~dp0..\fuchsbau_schluessel"
(echo %ZIEL%& echo %ADRESSE%) > "%MERKEN%"

:los
echo Server: %ZIEL%   Adresse: %ADRESSE%
echo (Zum Aendern die Datei fuchsbau_schluessel\server.txt loeschen.)
echo.
"%SystemRoot%\System32\tar.exe" -cf "%PAKET%" messenger_server.py requirements.txt einrichten.sh entfernen.sh sichern.sh updates
if errorlevel 1 goto fehler
echo Hochladen ... (fragt nach dem Passwort, wenn du keinen SSH-Schluessel hast)
scp "%PAKET%" "%ZIEL%:fuchsbau-chat.tar"
if errorlevel 1 goto fehler
echo Einrichten ... (fragt nach dem Passwort fuer sudo)
ssh -t "%ZIEL%" "rm -rf fuchsbau-chat-neu && mkdir fuchsbau-chat-neu && tar -xf fuchsbau-chat.tar -C fuchsbau-chat-neu && sudo bash fuchsbau-chat-neu/einrichten.sh '%ADRESSE%'; ok=$?; rm -rf fuchsbau-chat-neu fuchsbau-chat.tar; exit $ok"
if errorlevel 1 goto fehler
goto ende

:fehler
echo.
echo Das hat nicht geklappt, siehe Meldungen oben.
:ende
if exist "%PAKET%" del "%PAKET%"
echo.
pause
