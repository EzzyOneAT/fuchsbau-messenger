@echo off
title Testfuchs
cd /d "%~dp0.."
echo Der Testfuchs startet, das dauert beim ersten Mal etwas ...
call dart run bin/testfuchs.dart
if not errorlevel 1 goto ende
echo.
echo Hat nicht geklappt. Laeuft die App schon in Android Studio?
echo Wenn nicht: zuerst dort im Terminal "flutter pub get" eingeben.
:ende
pause
