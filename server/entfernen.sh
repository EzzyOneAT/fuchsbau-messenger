#!/bin/bash
# Entfernt den Messenger restlos vom Server. Das VPN bleibt, wie es ist.
#   sudo bash /opt/fuchsbau-chat/entfernen.sh
set -euo pipefail
NAME=fuchsbau-chat
PORT=8765
if [ "$(id -u)" != 0 ]; then
    echo "Bitte mit sudo starten."
    exit 1
fi
echo "Alle Konten, Schluessel und wartenden Nachrichten werden geloescht."
read -r -p 'Wirklich? Dann tippe "weg": ' antwort
[ "$antwort" = weg ] || { echo "Nichts passiert."; exit 0; }

systemctl disable -q --now "$NAME" || true
rm -rf "/etc/systemd/system/$NAME.service" "/etc/systemd/system/$NAME.service.d"
systemctl daemon-reload
if command -v ufw >/dev/null; then
    ufw delete allow "$PORT/tcp" >/dev/null 2>&1 || true
fi
rm -rf /opt/fuchsbau-chat /var/lib/fuchsbau-chat
userdel "$NAME" 2>/dev/null || true
echo "Der Messenger ist weg."
