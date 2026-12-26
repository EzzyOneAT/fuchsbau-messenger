@echo off
title Fuchsbau Messenger - neue Version
cd /d "%~dp0"
chcp 65001 >nul
call dart run bin/veroeffentlichen.dart %*
pause
