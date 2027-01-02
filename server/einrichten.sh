#!/bin/bash
# Richtet den Messenger auf einem gemieteten Ubuntu-Server ein. Beim naechsten
# Mal bringt es ihn nur auf den neuesten Stand, die Konten bleiben.
# Gestartet wird es von hochladen.bat.
#
# Alles liegt an vier Stellen. Der Rest des Servers bleibt unberuehrt:
#   /opt/fuchsbau-chat                          Programm und Updates
#   /var/lib/fuchsbau-chat                      Konten, Schluessel, Briefkasten
#   /etc/systemd/system/fuchsbau-chat.service   der Dienst
#   Benutzer "fuchsbau-chat"                    darf sich nicht anmelden
# entfernen.sh loescht genau das wieder.
set -euo pipefail
umask 022
export DEBIAN_FRONTEND=noninteractive

ADRESSE=${1:-}
NAME=fuchsbau-chat
PROGRAMM=/opt/$NAME
DATEN=/var/lib/$NAME
PORT=8765

if [ "$(id -u)" != 0 ] || [ -z "$ADRESSE" ]; then
    echo "So geht es: sudo bash einrichten.sh DEINE-ADRESSE.duckdns.org"
    exit 1
fi
cd "$(dirname "$0")"

echo "1/4  Benutzer und Ordner ..."
if ! id "$NAME" >/dev/null 2>&1; then
    useradd --system --user-group --home-dir "$DATEN" --no-create-home --shell /usr/sbin/nologin "$NAME"
fi
# Das Programm gehoert root. Selbst ein gehackter Messenger kann es nicht aendern.
install -d -m 755 "$PROGRAMM"
install -d -m 700 -o "$NAME" -g "$NAME" "$DATEN"

echo "2/4  Programm ..."
if ! python3 -m venv --help >/dev/null 2>&1 || ! python3 -c "import ensurepip" 2>/dev/null; then
    apt-get update -qq
    apt-get install -y -qq python3-venv >/dev/null
fi
install -m 644 messenger_server.py requirements.txt "$PROGRAMM"
install -m 755 entfernen.sh sichern.sh "$PROGRAMM"
[ -x "$PROGRAMM/venv/bin/pip" ] || python3 -m venv "$PROGRAMM/venv"
"$PROGRAMM/venv/bin/pip" install -q --disable-pip-version-check -r requirements.txt
chmod -R go-w "$PROGRAMM/venv"
rm -rf "$PROGRAMM/updates"
if [ -d updates ]; then
    cp -R updates "$PROGRAMM/updates"
    chmod -R u=rwX,go=rX "$PROGRAMM/updates"
fi

echo "3/4  Dienst ..."
# Fuer wartende Bilder und Videos: 10 GB bleiben immer frei, und nie ueber 19 GB
# (15 davon fuer Videos). Auf einem kleinen Server die Haelfte vom freien Platz.
GB=$((1024 * 1024 * 1024))
BELEGT=$(du -sB1 "$DATEN/dateien" 2>/dev/null | cut -f1 || true)
FREI=$(($(df --output=avail -B1 "$DATEN" | tail -1) + ${BELEGT:-0}))
PLATZ=$((FREI - 10 * GB > FREI / 2 ? FREI - 10 * GB : FREI / 2))
PLATZ=$((PLATZ < 19 * GB ? PLATZ : 19 * GB))
cat > "/etc/systemd/system/$NAME.service" <<EOF
[Unit]
Description=Fuchsbau Messenger
After=network-online.target
Wants=network-online.target

[Service]
User=$NAME
Group=$NAME
ExecStart=$PROGRAMM/venv/bin/python -B -u $PROGRAMM/messenger_server.py
Environment=FUCHSBAU_HOST=
Environment=FUCHSBAU_PORT=$PORT
Environment=FUCHSBAU_DB=$DATEN/messenger.db
Environment=FUCHSBAU_DATEIEN=$DATEN/dateien
Environment=FUCHSBAU_TLS=$DATEN/tls
Environment=FUCHSBAU_UPDATES=$PROGRAMM/updates
Environment=FUCHSBAU_MAX_SPEICHER=$PLATZ
Restart=always
RestartSec=5

# Grenzen, damit das VPN daneben immer genug Luft hat
MemoryMax=400M
CPUQuota=60%
TasksMax=50
LimitNOFILE=16384
Nice=5

# Eingesperrt: sieht und darf nur, was er braucht
UMask=0077
ReadWritePaths=$DATEN
ProtectSystem=strict
ProtectHome=yes
ProtectProc=invisible
ProcSubset=pid
ProtectClock=yes
ProtectControlGroups=yes
ProtectHostname=yes
ProtectKernelLogs=yes
ProtectKernelModules=yes
ProtectKernelTunables=yes
PrivateDevices=yes
PrivateTmp=yes
NoNewPrivileges=yes
CapabilityBoundingSet=
LockPersonality=yes
RemoveIPC=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
RestrictNamespaces=yes
RestrictRealtime=yes
RestrictSUIDSGID=yes
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallFilter=~@privileged @resources

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable -q "$NAME"
systemctl restart "$NAME"
if command -v ufw >/dev/null && [[ $(LC_ALL=C ufw status) == *"Status: active"* ]]; then
    ufw allow "$PORT/tcp" comment "Fuchsbau Messenger" >/dev/null
fi

echo "4/4  Pruefen ..."
for _ in $(seq 20); do
    sleep 0.5
    if [ -n "$(ss -Hltn "sport = :$PORT")" ]; then laeuft=1; break; fi
done
if [ -z "${laeuft:-}" ] || ! systemctl is-active -q "$NAME"; then
    echo
    echo "!! Der Messenger startet nicht. Das steht im Protokoll:"
    journalctl -u "$NAME" -n 20 --no-pager
    exit 1
fi
echo
echo "Fertig! Der Messenger laeuft und startet mit dem Server von selbst."
# Solange es keinen Chef gibt, erscheint hier seine Einladung.
runuser -u "$NAME" -- env FUCHSBAU_PORT="$PORT" FUCHSBAU_DB="$DATEN/messenger.db" \
    FUCHSBAU_TLS="$DATEN/tls" "$PROGRAMM/venv/bin/python" -B \
    "$PROGRAMM/messenger_server.py" --chef "$ADRESSE" "${2:-}"
