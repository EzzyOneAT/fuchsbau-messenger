@echo off
setlocal
title Fuchsbau Messenger - Server sichern
set "GEHEIM=%~dp0..\fuchsbau_schluessel"
set "MERKEN=%GEHEIM%\server.txt"
set "ORDNER=%GEHEIM%\server_sicherungen"
set "FERN=fuchsbau-sicherung.tar.gz"
if not exist "%MERKEN%" (
  echo Zuerst einmal hochladen.bat starten. Dort gibst du an, wo der Server ist.
  goto ende
)
set /p ZIEL=< "%MERKEN%"
for /f %%d in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HHmm"') do set "TAG=%%d"
if not defined TAG goto fehler
if not exist "%ORDNER%" mkdir "%ORDNER%"
set "DATEI=%ORDNER%\chat-server-%TAG%.tar.gz"

echo 1/3  Sicherung am Server erstellen ... (fragt nach dem Passwort fuer sudo)
ssh -t "%ZIEL%" "umask 077; rm -f %FERN%; sudo bash /opt/fuchsbau-chat/sichern.sh > %FERN%"
if errorlevel 1 goto fehler
echo.
echo 2/3  Herunterladen und am Server wieder loeschen ...
(echo get %FERN% "%DATEI:\=/%"& echo rm %FERN%) | sftp -q "%ZIEL%"
echo.
echo 3/3  Pruefen ...
if not exist "%DATEI%" goto fehler
"%SystemRoot%\System32\tar.exe" -xOzf "%DATEI%" messenger.db tls/schluessel.pem tls/zertifikat.pem > nul
if errorlevel 1 goto fehler
echo.
echo Fertig! Die Sicherung liegt hier:
echo   %DATEI%
echo Kopiere sie auch auf deinen USB-Stick. Gib sie niemandem: Damit koennte sich
echo jemand als dein Server ausgeben.
goto ende

:fehler
echo.
echo Das hat nicht geklappt, siehe Meldungen oben. Es gibt keine neue Sicherung.
if defined DATEI if exist "%DATEI%" del "%DATEI%"
:ende
echo.
pause
