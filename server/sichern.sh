#!/bin/bash
# Schreibt eine Sicherung der Konten in die Standardausgabe. Der Messenger
# laeuft dabei weiter. Benutzt wird das von sichern.bat.
#   sudo bash /opt/fuchsbau-chat/sichern.sh > sicherung.tar.gz
set -euo pipefail
NAME=fuchsbau-chat
if [ "$(id -u)" != 0 ]; then
    echo "Bitte mit sudo starten." >&2
    exit 1
fi
cd /
exec runuser -u "$NAME" -- env FUCHSBAU_DB="/var/lib/$NAME/messenger.db" \
    FUCHSBAU_TLS="/var/lib/$NAME/tls" "/opt/$NAME/venv/bin/python" -B \
    "/opt/$NAME/messenger_server.py" --sichern
