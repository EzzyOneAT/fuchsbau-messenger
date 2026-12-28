"""Fuchsbau Messenger - Server

Die Nachrichten sind Ende-zu-Ende-verschluesselt. Dieser Server bekommt
nur Geheimtext zu sehen und kann ihn nicht lesen.

Zusaetzlich laeuft jede Verbindung ueber TLS 1.3. Das Zertifikat erzeugt
der Server beim ersten Start selbst (Ordner "tls"). Aus ihm wird der
Server-Code berechnet, an dem die App den echten Server erkennt.
Der Ordner "tls" ist geheim! Geht er verloren, aendert sich der Code.

Was er speichert (in messenger.db):
  - Codes, Namen, wer mit wem verbunden ist
  - Gruppen: nur eine Zufallsnummer und wer dabei ist. Wie die Gruppe
    heisst, weiss er nicht.
  - OEFFENTLICHE Schluessel. Die geheimen bleiben auf den Handys.
  - den "Briefkasten": verschluesselte Nachrichten, bis sie abgeholt
    sind, aber NIE laenger als 24 Stunden
  - verschluesselte Bilder und Aufnahmen (Ordner "dateien"), nach denselben Regeln

Ein Konto bekommt nur, wer eine Einladung hat. Jede gilt einmal und 7 Tage.
Wer in der App einladen darf, bestimmt FUCHSBAU_EINLADEN:
  alle = jeder mit Konto, chef = nur der mit der ersten Einladung
Befehle:
  messenger_server.py --chef ADRESSE         zeigt sie, solange es keinen gibt
  messenger_server.py --chef ADRESSE neu     macht jemand anderen zum Chef
  messenger_server.py --einladung ADRESSE    eine gewoehnliche Einladung
  messenger_server.py --sichern > DATEI      Konten und TLS-Schluessel als tar.gz
"""

import asyncio
import base64
import hashlib
import hmac
import ipaddress
import json
import os
import re
import secrets
import socket
import sqlite3
import ssl
import sys
import tarfile
import tempfile
import time
from collections import Counter, defaultdict, deque
from contextlib import closing
from datetime import datetime, timedelta, timezone
from pathlib import Path

import segno
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID
from websockets.asyncio.server import broadcast, serve
from websockets.exceptions import ConnectionClosed

# --- Einstellungen -------------------------------------------------------
# Die os.environ-Werte benutzen nur die automatischen Tests.
PORT = int(os.environ.get("FUCHSBAU_PORT", 8765))
HOST = os.environ.get("FUCHSBAU_HOST", "0.0.0.0") or None  # leer = auch IPv6
DATENBANK = os.environ.get("FUCHSBAU_DB", Path(__file__).with_name("messenger.db"))
DATEI_ORDNER = Path(os.environ.get(
    "FUCHSBAU_DATEIEN", Path(__file__).with_name("dateien")))
UPDATE_ORDNER = Path(os.environ.get(
    "FUCHSBAU_UPDATES", Path(__file__).with_name("updates")))
TLS_ORDNER = Path(os.environ.get("FUCHSBAU_TLS", Path(__file__).with_name("tls")))
TLS_DATEIEN = "schluessel.pem", "zertifikat.pem"
MAX_NAME = 20
MAX_INHALT = 16_000     # Laenge einer verschluesselten Nachricht (Base64)
MAX_PAKET = 64 * 1024   # groesstes Paket (Schluessel sind lang)
MAX_VORRAT = 50         # Einmal-Schluessel pro Konto und Sorte
MAX_KONTEN = 200
MAX_UNBEKANNTE = 10     # Verbindungen pro Adresse, die noch nicht angemeldet sind
EINLADUNG_GILT = 7 * 24 * 60 * 60
MAX_EINLADUNGEN = int(os.environ.get("FUCHSBAU_MAX_EINLADUNGEN", 10))  # offene pro Konto, auch pro Minute
ALLE_LADEN_EIN = os.environ.get("FUCHSBAU_EINLADEN", "alle") == "alle"
MAX_BRIEFE = 200        # wartende Nachrichten pro Absender und Empfaenger
TAG = 24 * 60 * 60
MAX_FRIST = TAG         # laenger als 24 Stunden bleibt NICHTS liegen

# Bilder und Aufnahmen kommen in Stuecken. Jedes ist genau gleich lang: 40 KB Inhalt und
# 16 Bytes Echtheits-Siegel. So verraet auch die Laenge wenig.
STUECK = 40 * 1024 + 16
MAX_STUECKE = 1300      # pro Datei, etwa 50 MB
MAX_DATEIEN = 50        # wartende Dateien pro Absender
MAX_SPEICHER = int(os.environ.get("FUCHSBAU_MAX_SPEICHER", 4 * 1024**3))  # insgesamt
MAX_MITGLIEDER = 20     # pro Gruppe
MAX_GRUPPEN = 20        # pro Konto, das sie anlegt
MAX_AUF_EINMAL = 8      # so viele Stuecke schickt der Server pro Bitte

UPDATE_STUECK = 256 * 1024
UPDATE_AUF_EINMAL = 4

# So oft darf etwas pro Minute passieren:
MAX_UPDATE = 600        # Bitten um Update-Stuecke pro Konto
MAX_ANFRAGEN = 10       # Kontaktanfragen pro Konto
MAX_BUENDEL = 60        # Schluesselbuendel pro Konto
MAX_NACHRICHTEN = 1000  # pro Konto (in Gruppen zaehlt jeder Empfaenger)
MAX_GRUPPEN_AENDERN = 30  # Aenderungen an Gruppen pro Konto
MAX_NAMEN = 5          # so oft darf man sich pro Tag umbenennen
MAX_BLOCKIERT = 500
MAX_NEUE_KONTEN = int(os.environ.get("FUCHSBAU_MAX_NEU", 10))  # insgesamt

# Ohne 0/O und 1/I/L, weil man die beim Abtippen verwechselt.
ZEICHEN = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"
CODE_MUSTER = re.compile(rf"FUX(-[{ZEICHEN}]{{4}}){{4}}")
GRUPPEN_MUSTER = re.compile(r"[A-Za-z0-9_-]{16}")

# Stand eines Mitglieds
EINGELADEN, DABEI, WEG = 0, 1, 2

WOANDERS_ANGEMELDET = 4000  # eigene Nummer fuer "Verbindung ersetzt"

online = {}  # Code -> Verbindung
zeiten = defaultdict(deque)  # fuer die Begrenzungen pro Minute
unbekannte = Counter()  # Adresse -> Verbindungen ohne Anmeldung
db = None


# --- Datenbank -----------------------------------------------------------
def datenbank_oeffnen(pfad=DATENBANK):
    global db
    db = sqlite3.connect(pfad)
    # Geloeschtes wird in der Datei mit Nullen ueberschrieben, statt nur
    # als "frei" markiert zu werden.
    db.execute("PRAGMA secure_delete = ON")
    db.executescript(
        """
        CREATE TABLE IF NOT EXISTS konten (
            code TEXT PRIMARY KEY,
            geheim_hash TEXT NOT NULL,
            name TEXT NOT NULL,
            identitaet TEXT NOT NULL,  -- oeffentlicher Schluessel
            reg_id INTEGER NOT NULL
        );
        -- Oeffentliche Schluessel, mit denen andere eine Sitzung beginnen.
        CREATE TABLE IF NOT EXISTS schluessel (
            code TEXT NOT NULL, sorte TEXT NOT NULL, id INTEGER NOT NULL,
            daten TEXT NOT NULL, PRIMARY KEY (code, sorte, id)
        );
        CREATE TABLE IF NOT EXISTS anfragen (
            von TEXT NOT NULL, an TEXT NOT NULL, PRIMARY KEY (von, an)
        );
        -- Jede Freundschaft steht zweimal drin (A-B und B-A).
        CREATE TABLE IF NOT EXISTS kontakte (
            code TEXT NOT NULL, freund TEXT NOT NULL, PRIMARY KEY (code, freund)
        );
        -- Der Briefkasten. "inhalt" ist Geheimtext.
        CREATE TABLE IF NOT EXISTS briefe (
            nr INTEGER PRIMARY KEY AUTOINCREMENT,
            von TEXT NOT NULL, an TEXT NOT NULL, id TEXT NOT NULL,
            art INTEGER NOT NULL, inhalt TEXT NOT NULL,
            ablauf REAL NOT NULL,  -- danach wird geloescht
            UNIQUE (von, id)
        );
        CREATE TABLE IF NOT EXISTS gruppen (
            id TEXT PRIMARY KEY,
            chef TEXT NOT NULL,   -- nur er darf die Mitglieder aendern
            nr INTEGER NOT NULL   -- zaehlt die Fassungen der Mitgliederliste
        );
        CREATE TABLE IF NOT EXISTS mitglieder (
            gruppe TEXT NOT NULL, code TEXT NOT NULL, stand INTEGER NOT NULL,
            PRIMARY KEY (gruppe, code)
        );
        -- Verschluesselte Bilder und Aufnahmen. Der Inhalt liegt in DATEI_ORDNER/<nr>.
        DROP TABLE IF EXISTS dateien;  -- so hiess sie vor den Gruppen
        CREATE TABLE IF NOT EXISTS anhaenge (
            nr INTEGER PRIMARY KEY AUTOINCREMENT,
            von TEXT NOT NULL, id TEXT NOT NULL,
            stuecke INTEGER NOT NULL,
            ablauf REAL NOT NULL,
            UNIQUE (von, id)
        );
        -- Wer einen Anhang noch abholen muss.
        CREATE TABLE IF NOT EXISTS abholer (
            nr INTEGER NOT NULL, an TEXT NOT NULL, PRIMARY KEY (nr, an)
        );
        CREATE TABLE IF NOT EXISTS einladungen (
            hash TEXT PRIMARY KEY, ablauf REAL NOT NULL,
            chef INTEGER NOT NULL,  -- 1: Wer sie einloest, wird Chef.
            von TEXT NOT NULL DEFAULT ''  -- wer sie erstellt hat
        );
        CREATE TABLE IF NOT EXISTS chefs (code TEXT PRIMARY KEY);
        CREATE TABLE IF NOT EXISTS blockiert (
            wer TEXT NOT NULL, wen TEXT NOT NULL, PRIMARY KEY (wer, wen)
        );
        -- Womit man beweist, dass man die neueste Sicherung eines Kontos hat.
        CREATE TABLE IF NOT EXISTS sicherungen (code TEXT PRIMARY KEY, hash TEXT NOT NULL);
        """
    )
    # In der ersten Fassung gab es die Spalte "von" noch nicht.
    if "von" not in [z[1] for z in abfrage("PRAGMA table_info(einladungen)")]:
        db.execute("ALTER TABLE einladungen ADD COLUMN von TEXT NOT NULL DEFAULT ''")


def abfrage(sql, *werte):
    # Die Fragezeichen im SQL fuellt sqlite3 selbst. So kann niemand
    # ueber einen Namen eigene Datenbank-Befehle einschleusen.
    return db.execute(sql, werte).fetchall()


def name_von(code):
    zeilen = abfrage("SELECT name FROM konten WHERE code = ?", code)
    return zeilen[0][0] if zeilen else None


def sind_kontakte(a, b):
    return bool(abfrage("SELECT 1 FROM kontakte WHERE code = ? AND freund = ?", a, b))


def hat_blockiert(wer, wen):
    return bool(abfrage("SELECT 1 FROM blockiert WHERE wer = ? AND wen = ?", wer, wen))


def darf_schreiben(a, b):
    """Kontakte duerfen immer, sonst nur Mitglieder derselben Gruppe."""
    return sind_kontakte(a, b) or in_einer_gruppe(a, b)


def in_einer_gruppe(a, b):
    return bool(abfrage(
        "SELECT 1 FROM mitglieder x JOIN mitglieder y ON x.gruppe = y.gruppe "
        "WHERE x.code = ? AND y.code = ? AND x.stand = ? AND y.stand = ?", a, b, DABEI, DABEI))


def mitglieder_von(gruppe):
    return [z[0] for z in abfrage("SELECT code FROM mitglieder WHERE gruppe = ?", gruppe)]


def freunde_von(code):
    return [z[0] for z in abfrage("SELECT freund FROM kontakte WHERE code = ?", code)]


def ist_chef(code):
    return bool(abfrage("SELECT 1 FROM chefs WHERE code = ?", code))


def darf_einladen(code):
    return ALLE_LADEN_EIN or ist_chef(code)


def melden(text):
    """Nur im Fenster zu Hause. Am gemieteten Server soll in keinem Protokoll
    stehen, wer wann online war."""
    if sys.stdout.isatty():
        print(text)


def hash_von(geheim):
    """Der Server merkt sich nur den Fingerabdruck des Geheimnisses."""
    return hashlib.sha256(geheim.encode()).hexdigest()


def code_aus_schluessel(identitaet):
    """Berechnet den FUX-Code aus dem oeffentlichen Schluessel.

    Dieselbe Rechnung macht auch die App. Wuerde jemand (auch dieser
    Server!) einen falschen Schluessel unterschieben, passt der Code nicht
    mehr dazu, und die App lehnt ihn ab. Die 20000 Runden machen es
    teuer, einen anderen Schluessel mit demselben Code zu suchen.
    """
    return "FUX-" + kurzcode(identitaet, b"Fuchsbau-Code-1")


def kurzcode(daten, salz):
    rest = int.from_bytes(hashlib.pbkdf2_hmac("sha512", daten, salz, 20_000, 32), "big")
    zeichen = ""
    for _ in range(16):
        rest, stelle = divmod(rest, len(ZEICHEN))
        zeichen += ZEICHEN[stelle]
    return "-".join(zeichen[i:i + 4] for i in range(0, 16, 4))


# --- TLS -----------------------------------------------------------------
def tls_erzeugen(ordner):
    """Erzeugt einmalig einen geheimen Schluessel und das Zertifikat dazu."""
    ordner.mkdir(parents=True, exist_ok=True)
    schluessel = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Fuchsbau Messenger")])
    jetzt = datetime.now(timezone.utc)
    zertifikat = (
        x509.CertificateBuilder()
        .subject_name(name)
        .issuer_name(name)
        .public_key(schluessel.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(jetzt - timedelta(days=1))
        .not_valid_after(jetzt + timedelta(days=20 * 365))
        .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
        .sign(schluessel, hashes.SHA256())
    )
    geheim = schluessel.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption())
    # 0o600: Unter Linux darf nur der eigene Benutzer die Datei lesen.
    schluessel_datei, zertifikat_datei = (ordner / name for name in TLS_DATEIEN)
    datei = os.open(schluessel_datei, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(datei, "wb") as f:
        f.write(geheim)
    zertifikat_datei.write_bytes(zertifikat.public_bytes(serialization.Encoding.PEM))


def tls_laden(ordner=TLS_ORDNER):
    """Gibt die TLS-Einstellungen und den Server-Code zurueck."""
    schluessel, zertifikat = (ordner / name for name in TLS_DATEIEN)
    if not schluessel.exists() and not zertifikat.exists():
        tls_erzeugen(ordner)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version = ssl.TLSVersion.TLSv1_3
    tls.load_cert_chain(zertifikat, schluessel)
    der = ssl.PEM_cert_to_DER_cert(zertifikat.read_text())
    return tls, "SRV-" + kurzcode(der, b"Fuchsbau-Server-1")


# --- Hilfsfunktionen -----------------------------------------------------
def paket_lesen(roh):
    """Macht aus dem empfangenen Text ein Dictionary. Bei Unsinn: None."""
    try:
        paket = json.loads(roh)
    except (ValueError, RecursionError):
        return None
    return paket if isinstance(paket, dict) else None


def text_holen(paket, feld):
    wert = paket.get(feld)
    if not isinstance(wert, str):
        return ""
    try:
        wert.encode()
    except UnicodeEncodeError:  # halbe Zeichen, an denen die Datenbank scheitert
        return ""
    return wert.strip()


def bytes_holen(paket, feld, laenge):
    """Liest Base64 mit genau dieser Laenge. Sonst None."""
    try:
        daten = base64.b64decode(text_holen(paket, feld), validate=True)
    except ValueError:
        return None
    return daten if len(daten) == laenge else None


def zahl_holen(paket, feld):
    wert = paket.get(feld)
    ok = isinstance(wert, int) and not isinstance(wert, bool) and 0 < wert < 2**24
    return wert if ok else None


def name_gut(name):
    # isprintable: keine unsichtbaren Zeichen, mit denen man tricksen kann
    return 0 < len(name) <= MAX_NAME and name.isprintable()


def zu_oft(schluessel, grenze, sekunden=60):
    """True, wenn etwas in der letzten Minute (oder so) schon zu oft passiert ist."""
    jetzt = time.monotonic()
    liste = zeiten[schluessel]
    while liste and jetzt - liste[0] > sekunden:
        liste.popleft()
    if len(liste) >= grenze:
        return True
    liste.append(jetzt)
    return False


def senden(code, paket):
    """Schickt ein Paket an ein Konto. False, wenn es nicht online ist."""
    verbindung = online.get(code)
    if verbindung is None:
        return False
    broadcast([verbindung], json.dumps(paket))
    return True


def fehler(code, text, art=""):
    senden(code, {"typ": "fehler", "text": text, "art": art})


def liste_senden(code):
    """Schickt einem Konto den aktuellen Stand von Kontakten und Anfragen."""
    kontakte = abfrage(
        "SELECT k.code, k.name, k.identitaet FROM kontakte f JOIN konten k ON k.code = f.freund "
        "WHERE f.code = ? ORDER BY k.name COLLATE NOCASE", code)
    eingang = abfrage(
        "SELECT k.code, k.name FROM anfragen a JOIN konten k ON k.code = a.von "
        "WHERE a.an = ? AND a.von NOT IN (SELECT wen FROM blockiert WHERE wer = a.an) "
        "ORDER BY a.rowid", code)
    ausgang = abfrage("SELECT an FROM anfragen WHERE von = ? ORDER BY rowid", code)
    gruppen = abfrage(
        "SELECT g.id, g.chef, g.nr FROM mitglieder m JOIN gruppen g ON g.id = m.gruppe "
        "WHERE m.code = ? AND m.stand != ?", code, WEG)
    blockiert = [z[0] for z in abfrage("SELECT wen FROM blockiert WHERE wer = ?", code)]
    # Wer blockiert ist, sieht den anderen einfach nie mehr online.
    unsichtbar = {z[0] for z in abfrage("SELECT wer FROM blockiert WHERE wen = ?", code)}
    senden(code, {
        "typ": "liste",
        "kontakte": [
            {"code": c, "name": n, "identitaet": i, "online": c in online and c not in unsichtbar}
            for c, n, i in kontakte],
        "blockiert": blockiert,
        "anfragen": [{"code": c, "name": n} for c, n in eingang],
        "gesendet": [z[0] for z in ausgang],
        "gruppen": [
            {"id": g, "chef": chef, "nr": nr, "mitglieder": [
                {"code": c, "stand": stand, "identitaet": i}
                for c, stand, i in abfrage(
                    "SELECT m.code, m.stand, k.identitaet FROM mitglieder m "
                    "LEFT JOIN konten k ON k.code = m.code WHERE m.gruppe = ?", g)]}
            for g, chef, nr in gruppen],
    })


# --- Einladungen ----------------------------------------------------------
def einladung_erzeugen(chef=False, von=""):
    """Der Server merkt sich nur den Fingerabdruck, wie beim Geheimnis."""
    zeichen = "".join(secrets.choice(ZEICHEN) for _ in range(16))
    code = "EIN-" + "-".join(zeichen[i:i + 4] for i in range(0, 16, 4))
    with db:
        if chef:  # Es soll immer nur eine davon geben.
            db.execute("DELETE FROM einladungen WHERE chef = 1")
        db.execute("INSERT INTO einladungen (hash, ablauf, chef, von) VALUES (?, ?, ?, ?)",
                   (hash_von(code), time.time() + EINLADUNG_GILT, int(chef), von))
        # Zu viele offene? Dann verfallen die aeltesten.
        db.execute("DELETE FROM einladungen WHERE chef = 0 AND von = ? AND rowid NOT IN "
                   "(SELECT rowid FROM einladungen WHERE chef = 0 AND von = ? "
                   "ORDER BY rowid DESC LIMIT ?)", (von, von, MAX_EINLADUNGEN))
    return code


def einladung_finden(code):
    """None = ungueltig. Sonst (Fingerabdruck, Chef?)."""
    zeilen = abfrage("SELECT hash, chef FROM einladungen WHERE hash = ? AND ablauf > ?",
                     hash_von(code), time.time())
    return zeilen[0] if zeilen else None


def einladen(ich, paket):
    if not darf_einladen(ich) or zu_oft(("einladung", ich), MAX_EINLADUNGEN):
        return fehler(ich, "Gerade kannst du niemanden einladen.", "einladung")
    senden(ich, {"typ": "einladung", "code": einladung_erzeugen(von=ich)})


# --- Was ein angemeldetes Handy tun darf -----------------------------------
def kontakt_eintragen(a, b):
    with db:
        db.execute("DELETE FROM anfragen WHERE (von=? AND an=?) OR (von=? AND an=?)", (a, b, b, a))
        db.executemany("INSERT OR IGNORE INTO kontakte VALUES (?, ?)", [(a, b), (b, a)])
    liste_senden(a)
    liste_senden(b)


def briefe_loeschen(a, b):
    """Wirft alles weg, was zwischen zwei Konten noch unterwegs ist."""
    for von, an in ((a, b), (b, a)):
        db.execute("DELETE FROM briefe WHERE von=? AND an=?", (von, an))
        db.execute("DELETE FROM abholer WHERE an=? AND nr IN "
                   "(SELECT nr FROM anhaenge WHERE von=?)", (an, von))


def anfrage_stellen(ich, paket):
    ziel = text_holen(paket, "code")
    if zu_oft(("anfrage", ich), MAX_ANFRAGEN):
        fehler(ich, "Zu viele Anfragen. Warte bitte eine Minute.")
    elif ziel == ich:
        fehler(ich, "Das ist dein eigener Code.")
    elif not CODE_MUSTER.fullmatch(ziel) or name_von(ziel) is None:
        fehler(ich, "Diesen Code gibt es nicht.")
    elif sind_kontakte(ich, ziel):
        fehler(ich, "Ihr seid schon verbunden.")
    elif abfrage("SELECT 1 FROM anfragen WHERE von = ? AND an = ?", ziel, ich):
        # Der andere hat mich auch schon angefragt: Dann passt es sofort.
        kontakt_eintragen(ich, ziel)
    else:
        with db:
            db.execute("INSERT OR IGNORE INTO anfragen VALUES (?, ?)", (ich, ziel))
        liste_senden(ich)
        liste_senden(ziel)


def anfrage_annehmen(ich, paket):
    von = text_holen(paket, "code")
    # Wichtig: Annehmen geht nur, wenn es die Anfrage wirklich gibt.
    if abfrage("SELECT 1 FROM anfragen WHERE von = ? AND an = ?", von, ich):
        kontakt_eintragen(ich, von)


def anfrage_loeschen(ich, paket):
    """Ablehnen (Eingang) oder zurueckziehen (Ausgang)."""
    anderer = text_holen(paket, "code")
    with db:
        db.execute("DELETE FROM anfragen WHERE (von=? AND an=?) OR (von=? AND an=?)",
                   (anderer, ich, ich, anderer))
    liste_senden(ich)
    liste_senden(anderer)


def kontakt_entfernen(ich, paket):
    anderer = text_holen(paket, "code")
    with db:
        db.execute("DELETE FROM kontakte WHERE (code=? AND freund=?) OR (code=? AND freund=?)",
                   (ich, anderer, anderer, ich))
        # Offene Einladungen in Gruppen gelten dann auch nicht mehr.
        db.executemany(
            "UPDATE mitglieder SET stand=? WHERE stand=? AND code=? "
            "AND gruppe IN (SELECT id FROM gruppen WHERE chef=?)",
            [(WEG, EINGELADEN, ich, anderer), (WEG, EINGELADEN, anderer, ich)])
        if not darf_schreiben(ich, anderer):
            briefe_loeschen(ich, anderer)
    dateien_abgleichen()
    liste_senden(ich)
    liste_senden(anderer)


def name_aendern(ich, paket):
    name = text_holen(paket, "name")
    if not name_gut(name):
        return fehler(ich, f"Der Name muss 1 bis {MAX_NAME} normale Zeichen haben.", "name")
    if name != name_von(ich):
        if zu_oft(("name", ich), MAX_NAMEN, TAG):
            return fehler(ich, f"Den Namen kann man nur {MAX_NAMEN}-mal am Tag aendern.", "name")
        with db:
            db.execute("UPDATE konten SET name = ? WHERE code = ?", (name, ich))
        angefragt = [z[0] for z in abfrage("SELECT an FROM anfragen WHERE von = ?", ich)]
        for code in (*freunde_von(ich), *angefragt):
            liste_senden(code)
    senden(ich, {"typ": "name", "name": name})


def blockieren(ich, paket):
    """Der Blockierte erfaehrt davon nichts. Alles sieht aus wie "offline"."""
    anderer = text_holen(paket, "code")
    if anderer == ich or not CODE_MUSTER.fullmatch(anderer):
        return
    with db:
        if paket.get("an") is not True:
            db.execute("DELETE FROM blockiert WHERE wer=? AND wen=?", (ich, anderer))
        elif abfrage("SELECT COUNT(*) FROM blockiert WHERE wer=?", ich)[0][0] < MAX_BLOCKIERT:
            db.execute("INSERT OR IGNORE INTO blockiert VALUES (?, ?)", (ich, anderer))
    liste_senden(ich)
    liste_senden(anderer)


def sicherung_merken(ich, paket):
    """Es gilt immer nur die neueste Sicherung."""
    geheim = text_holen(paket, "geheim")
    if 32 <= len(geheim) <= 100:
        with db:
            db.execute("INSERT OR REPLACE INTO sicherungen VALUES (?, ?)", (ich, hash_von(geheim)))
        senden(ich, {"typ": "sicherung_ok"})


# --- Gruppen ---------------------------------------------------------------
# Der Server prueft damit nur, wer wem schreiben darf. An wen eine App ihre
# Nachrichten verschluesselt, entscheidet die Mitgliederliste, die der Chef
# Ende-zu-Ende-verschluesselt verschickt. Der Server kann also niemanden
# heimlich in eine Gruppe setzen.
def gruppe_setzen(ich, paket):
    """Der Chef legt eine Gruppe an oder aendert, wer dabei ist."""
    nummer, nr, codes = text_holen(paket, "id"), zahl_holen(paket, "nr"), paket.get("mitglieder")
    if (not GRUPPEN_MUSTER.fullmatch(nummer) or nr is None or not isinstance(codes, list)
            or len(codes) > MAX_MITGLIEDER
            or not all(isinstance(c, str) and CODE_MUSTER.fullmatch(c) for c in codes)):
        return
    neu = {*codes, ich}
    alt = set(mitglieder_von(nummer))
    gruppe = abfrage("SELECT chef, nr FROM gruppen WHERE id=?", nummer)
    if gruppe and (gruppe[0][0] != ich or (gruppe[0][1] == nr and alt == neu)):
        return  # nicht der Chef, oder es hat sich nichts geaendert
    if len(neu) > MAX_MITGLIEDER or zu_oft(("gruppe", ich), MAX_GRUPPEN_AENDERN):
        return fehler(ich, "Die Gruppe konnte nicht geaendert werden.")
    if not gruppe and abfrage(
            "SELECT COUNT(*) FROM gruppen WHERE chef=?", ich)[0][0] >= MAX_GRUPPEN:
        return fehler(ich, "Du hast schon zu viele Gruppen.")

    def anfangs(code):
        if code == ich:
            return DABEI
        # Einladen darf man nur Kontakte. Zustimmen muss jeder selbst.
        return EINGELADEN if sind_kontakte(ich, code) else WEG

    dazu = {c: anfangs(c) for c in neu - alt}
    with db:
        db.execute("INSERT OR REPLACE INTO gruppen VALUES (?, ?, ?)", (nummer, ich, nr))
        db.executemany("DELETE FROM mitglieder WHERE gruppe=? AND code=?",
                       [(nummer, c) for c in alt - neu])
        db.executemany("INSERT INTO mitglieder VALUES (?, ?, ?)",
                       [(nummer, c, stand) for c, stand in dazu.items()])
    for code in alt | {c for c, stand in dazu.items() if stand != WEG}:
        liste_senden(code)


def gruppe_beitreten(ich, paket):
    nummer = text_holen(paket, "id")
    with db:
        neu = db.execute("UPDATE mitglieder SET stand=? WHERE gruppe=? AND code=? AND stand=?",
                         (DABEI, nummer, ich, EINGELADEN)).rowcount
    if neu:
        for code in mitglieder_von(nummer):
            liste_senden(code)


def gruppe_verlassen(ich, paket):
    """Austreten oder ablehnen. Geht der Chef, ist die Gruppe aufgeloest."""
    nummer = text_holen(paket, "id")
    betroffen = mitglieder_von(nummer)
    with db:
        geaendert = austreten(ich, nummer)
    if geaendert:
        for code in betroffen:
            liste_senden(code)


def austreten(ich, nummer):
    """True, wenn sich etwas geaendert hat."""
    if db.execute("DELETE FROM gruppen WHERE id=? AND chef=?", (nummer, ich)).rowcount:
        return db.execute("DELETE FROM mitglieder WHERE gruppe=?", (nummer,)).rowcount > 0
    # Bleibt als "weg" stehen, bis der Chef seine Liste angepasst hat.
    return db.execute("UPDATE mitglieder SET stand=? WHERE gruppe=? AND code=? AND stand!=?",
                      (WEG, nummer, ich, WEG)).rowcount > 0


# Sorte: (Laenge des Schluessels, mit Unterschrift?, Einmal-Schluessel?)
SORTEN = {
    "signiert": (33, True, False),
    "kyber_dauer": (1569, True, False),
    "einmal": (33, False, True),
    "kyber_einmal": (1569, True, True),
}


def schluessel_ablegen(ich, paket):
    """Nimmt neue oeffentliche Schluessel eines Kontos an."""
    neu = []
    for sorte, (laenge, unterschrieben, _) in SORTEN.items():
        liste = paket.get(sorte, [])
        if not isinstance(liste, list) or len(liste) > MAX_VORRAT:
            return
        for eintrag in liste:
            if not isinstance(eintrag, dict):
                return
            nummer = zahl_holen(eintrag, "id")
            if nummer is None or bytes_holen(eintrag, "schluessel", laenge) is None:
                return
            if unterschrieben and bytes_holen(eintrag, "unterschrift", 64) is None:
                return
            felder = ("id", "schluessel", "unterschrift") if unterschrieben else ("id", "schluessel")
            neu.append((ich, sorte, nummer, json.dumps({f: eintrag[f] for f in felder})))
    with db:
        for sorte, (_, _, einmal) in SORTEN.items():
            if not einmal and any(n[1] == sorte for n in neu):
                db.execute("DELETE FROM schluessel WHERE code=? AND sorte=?", (ich, sorte))
        db.executemany("INSERT OR REPLACE INTO schluessel VALUES (?, ?, ?, ?)", neu)
        for sorte in ("einmal", "kyber_einmal"):  # Vorrat begrenzen
            db.execute(
                "DELETE FROM schluessel WHERE code=? AND sorte=? AND id NOT IN "
                "(SELECT id FROM schluessel WHERE code=? AND sorte=? ORDER BY id DESC LIMIT ?)",
                (ich, sorte, ich, sorte, MAX_VORRAT))


def buendel_geben(ich, paket):
    """Gibt die Schluessel heraus, mit denen man jemandem erstmals schreibt."""
    code = text_holen(paket, "code")
    if not darf_schreiben(ich, code) or zu_oft(("buendel", ich), MAX_BUENDEL):
        senden(ich, {"typ": "buendel", "code": code, "ok": False})
        return
    antwort = {"typ": "buendel", "code": code}
    antwort["identitaet"], antwort["reg_id"] = abfrage(
        "SELECT identitaet, reg_id FROM konten WHERE code=?", code)[0]
    with db:
        for sorte, (_, _, einmal) in SORTEN.items():
            zeilen = abfrage(
                "SELECT id, daten FROM schluessel WHERE code=? AND sorte=? ORDER BY id LIMIT 1",
                code, sorte)
            if not zeilen:
                continue
            antwort[sorte] = json.loads(zeilen[0][1])
            if einmal:  # wirklich nur EINMAL herausgeben
                db.execute("DELETE FROM schluessel WHERE code=? AND sorte=? AND id=?",
                           (code, sorte, zeilen[0][0]))
    antwort["ok"] = "signiert" in antwort and "kyber_dauer" in antwort
    senden(ich, antwort)
    vorrat_melden(code)


def vorrat_melden(code):
    """Sagt einem Konto, wie viele Einmal-Schluessel noch da sind."""
    def anzahl(sorte):
        return abfrage(
            "SELECT COUNT(*) FROM schluessel WHERE code=? AND sorte=?", code, sorte)[0][0]
    senden(code, {
        "typ": "vorrat",
        "einmal": min(anzahl("einmal"), anzahl("kyber_einmal")),
        "dauer": min(anzahl("signiert"), anzahl("kyber_dauer")),
    })


def nachricht_annehmen(ich, paket):
    """Legt eine Nachricht in den Briefkasten und stellt sie wenn moeglich zu.

    Erst wenn das Handy des Empfaengers "erhalten" meldet, wird sie hier
    geloescht. So geht bei einem Verbindungsabbruch nichts verloren.
    """
    nummer = text_holen(paket, "id")
    if not 0 < len(nummer) <= 40:
        return

    def ablehnen(grund):
        senden(ich, {"typ": "abgelehnt", "id": nummer, "text": grund})

    an = text_holen(paket, "an")
    inhalt = text_holen(paket, "inhalt")
    art = paket.get("art")
    frist = zahl_holen(paket, "frist")
    if art not in (2, 3) or frist is None or not 0 < len(inhalt) <= MAX_INHALT:
        return ablehnen("Ungueltige Nachricht.")
    if not darf_schreiben(ich, an):
        return ablehnen("Ihr seid nicht verbunden.")
    if zu_oft(("nachricht", ich), MAX_NACHRICHTEN):
        return ablehnen("Zu viele Nachrichten. Warte bitte eine Minute.")
    # Von Blockierten kommt nur an, was fuer eine gemeinsame Gruppe sein kann.
    # Ob es das wirklich ist, sieht erst die App. Sonst bleibt ein leerer Brief
    # liegen, damit es fuer den Absender wie "offline" aussieht.
    if hat_blockiert(an, ich) and not in_einer_gruppe(ich, an):
        inhalt = ""
    # Schon da? Dann hat die App nach einem Abbruch noch einmal gesendet.
    if not abfrage("SELECT 1 FROM briefe WHERE von=? AND id=?", ich, nummer):
        if abfrage("SELECT COUNT(*) FROM briefe WHERE von=? AND an=?", ich, an)[0][0] >= MAX_BRIEFE:
            return ablehnen("Der Briefkasten ist voll.")
        ablauf = time.time() + min(frist, MAX_FRIST)
        with db:
            nr = db.execute(
                "INSERT INTO briefe (von, an, id, art, inhalt, ablauf) VALUES (?,?,?,?,?,?)",
                (ich, an, nummer, art, inhalt, ablauf)).lastrowid
        if inhalt:
            brief_senden(an, nr, ich, art, inhalt)
    senden(ich, {"typ": "angenommen", "id": nummer})


def brief_senden(an, nr, von, art, inhalt):
    # Den Absender setzt der SERVER ein, und die App prueft zusaetzlich mit
    # dem Schluessel, ob das wirklich stimmt.
    senden(an, {"typ": "nachricht", "nr": nr, "von": von, "art": art, "inhalt": inhalt})


def nachricht_erhalten(ich, paket):
    """Das Handy hat die Nachricht sicher gespeichert: hier loeschen."""
    nr = paket.get("nr")
    if not isinstance(nr, int) or isinstance(nr, bool) or not 0 < nr < 2**62:
        return
    zeilen = abfrage("SELECT von, id FROM briefe WHERE nr=? AND an=?", nr, ich)
    if zeilen:
        with db:
            db.execute("DELETE FROM briefe WHERE nr=?", (nr,))
        senden(zeilen[0][0], {"typ": "zugestellt", "id": zeilen[0][1]})


def nachricht_kuerzen(ich, paket):
    """Der Absender will, dass etwas frueher verschwindet. Laenger geht nie."""
    nummer, frist = text_holen(paket, "id"), zahl_holen(paket, "frist")
    if frist is None or zu_oft(("kuerzen", ich), MAX_NACHRICHTEN):
        return
    ablauf = time.time() + frist
    with db:
        db.execute("UPDATE briefe SET ablauf = MIN(ablauf, ?) WHERE von=? AND id=?",
                   (ablauf, ich, nummer))
        # In einer Gruppe heisst der Brief "Nachricht.Empfaenger".
        db.execute("UPDATE anhaenge SET ablauf = MIN(ablauf, ?) WHERE von=? AND id=?",
                   (ablauf, ich, nummer.split(".")[0]))


def briefkasten_leeren(code):
    """Nach dem Anmelden: Was wartet auf mich, was von mir ist noch da?"""
    abgelaufene_loeschen()
    eigene = [z[0] for z in abfrage("SELECT id FROM briefe WHERE von=?", code)]
    senden(code, {"typ": "wartend", "ids": eigene})
    for brief in abfrage(
            "SELECT nr, von, art, inhalt FROM briefe WHERE an=? AND inhalt != '' ORDER BY nr", code):
        brief_senden(code, *brief)


def abgelaufene_loeschen():
    with db:
        db.execute("DELETE FROM briefe WHERE ablauf <= ?", (time.time(),))
        db.execute("DELETE FROM einladungen WHERE ablauf <= ?", (time.time(),))
        weg = db.execute("DELETE FROM anhaenge WHERE ablauf <= ?", (time.time(),)).rowcount
    if weg:
        dateien_abgleichen()


# --- Dateien ---------------------------------------------------------------
# Ablauf: datei_neu -> datei_ok (ab welchem Stueck?) -> datei_stueck ... Erst
# wenn alles da ist, schickt die App die Nachricht mit dem Schluessel. Jeder
# Empfaenger holt sich die Stuecke und meldet datei_fertig. Haben es alle,
# wird hier geloescht.
def datei_pfad(nr):
    return DATEI_ORDNER / str(nr)


def stuecke_da(nr):
    """Wie viele ganze Stuecke schon da sind (nach einem Abbruch wichtig)."""
    try:
        return datei_pfad(nr).stat().st_size // STUECK
    except FileNotFoundError:
        return 0


def dateien_abgleichen():
    """Loescht jeden Anhang, den niemand mehr abholen muss."""
    with db:
        db.execute("DELETE FROM anhaenge WHERE nr NOT IN (SELECT nr FROM abholer)")
        db.execute("DELETE FROM abholer WHERE nr NOT IN (SELECT nr FROM anhaenge)")
    bekannt = {str(z[0]) for z in abfrage("SELECT nr FROM anhaenge")}
    for pfad in DATEI_ORDNER.iterdir():
        if pfad.name not in bekannt:
            pfad.unlink(missing_ok=True)


def datei_anlegen(ich, paket):
    nummer = text_holen(paket, "id")
    if not 0 < len(nummer) <= 40:
        return

    def ablehnen(grund):
        senden(ich, {"typ": "datei_abgelehnt", "id": nummer, "text": grund})

    an = paket.get("an")
    stuecke = zahl_holen(paket, "stuecke")
    frist = zahl_holen(paket, "frist")
    if stuecke is None or stuecke > MAX_STUECKE or frist is None:
        return ablehnen("Der Anhang ist zu gross.")
    if not isinstance(an, list) or len(an) > MAX_MITGLIEDER:
        return ablehnen("Ungueltiger Anhang.")
    empfaenger = {a for a in an if isinstance(a, str) and darf_schreiben(ich, a)}
    if not empfaenger:
        return ablehnen("Ihr seid nicht verbunden.")
    # Schon angefangen? Dann nach dem letzten ganzen Stueck weitermachen.
    zeilen = abfrage("SELECT nr, stuecke FROM anhaenge WHERE von=? AND id=?", ich, nummer)
    if zeilen:
        nr = zeilen[0][0]
        if zeilen[0][1] != stuecke:
            return ablehnen("Ungueltiger Anhang.")
    else:
        if zu_oft(("datei", ich), MAX_NACHRICHTEN):
            return ablehnen("Zu viele Anhaenge. Warte bitte eine Minute.")
        if abfrage("SELECT COUNT(*) FROM anhaenge WHERE von=?", ich)[0][0] >= MAX_DATEIEN:
            return ablehnen("Es warten schon zu viele Anhaenge.")
        belegt = abfrage("SELECT COALESCE(SUM(stuecke), 0) FROM anhaenge")[0][0]
        if (belegt + stuecke) * STUECK > MAX_SPEICHER:
            return ablehnen("Der Server hat gerade keinen Platz mehr.")
        with db:
            nr = db.execute(
                "INSERT INTO anhaenge (von, id, stuecke, ablauf) VALUES (?,?,?,?)",
                (ich, nummer, stuecke, time.time() + min(frist, MAX_FRIST))).lastrowid
            db.executemany("INSERT INTO abholer VALUES (?, ?)", [(nr, a) for a in empfaenger])
    senden(ich, {"typ": "datei_ok", "id": nummer, "ab": stuecke_da(nr)})


def datei_stueck(ich, paket):
    nummer = text_holen(paket, "id")
    zeilen = abfrage("SELECT nr, stuecke FROM anhaenge WHERE von=? AND id=?", ich, nummer)
    daten = bytes_holen(paket, "daten", STUECK)
    if not zeilen or daten is None:
        return
    nr, stuecke = zeilen[0]
    da = stuecke_da(nr)
    # Nur genau das naechste Stueck. Nichts ueberschreiben, nichts auslassen.
    if paket.get("nr") == da and da < stuecke:
        try:
            with open(datei_pfad(nr), "r+b" if da else "wb") as f:
                f.seek(da * STUECK)
                f.write(daten)
        except OSError as problem:
            print(f"!! Speichern fehlgeschlagen: {problem}")
            return
        da += 1
    senden(ich, {"typ": "datei_ok", "id": nummer, "ab": da})


def datei_holen(ich, paket):
    von, nummer, ab = text_holen(paket, "von"), text_holen(paket, "id"), paket.get("ab")
    if not isinstance(ab, int) or isinstance(ab, bool) or not 0 <= ab < MAX_STUECKE:
        return
    zeilen = abfrage(
        "SELECT nr, stuecke FROM anhaenge JOIN abholer USING (nr) "
        "WHERE von=? AND id=? AND an=?", von, nummer, ich)
    if not zeilen or stuecke_da(zeilen[0][0]) < zeilen[0][1]:
        senden(ich, {"typ": "datei_weg", "von": von, "id": nummer})
        return
    nr, stuecke = zeilen[0]
    with open(datei_pfad(nr), "rb") as f:
        f.seek(ab * STUECK)
        for i in range(ab, min(ab + MAX_AUF_EINMAL, stuecke)):
            senden(ich, {
                "typ": "datei_stueck", "von": von, "id": nummer, "nr": i,
                "daten": base64.b64encode(f.read(STUECK)).decode()})


def datei_fertig(ich, paket):
    """Dieser Empfaenger hat den ganzen Anhang."""
    with db:
        weg = db.execute(
            "DELETE FROM abholer WHERE an=? AND nr IN (SELECT nr FROM anhaenge WHERE von=? AND id=?)",
            (ich, text_holen(paket, "von"), text_holen(paket, "id"))).rowcount
    if weg:
        dateien_abgleichen()


# --- Updates ---------------------------------------------------------------
# neue_version.bat legt hier eine neue Fassung der App ab. Der Server reicht
# sie nur weiter. Ob sie echt ist, prueft jede App selbst an der Unterschrift.
def update_melden(code):
    try:
        angaben = json.loads((UPDATE_ORDNER / "angaben.json").read_text("utf-8"))
        senden(code, {"typ": "update", "angaben": angaben["angaben"],
                      "unterschrift": angaben["unterschrift"]})
    except FileNotFoundError:
        pass
    except (OSError, ValueError, KeyError, TypeError) as problem:
        print(f"!! server/updates ist beschaedigt: {problem}")


def update_holen(ich, paket):
    endung = {"android": "apk", "windows": "zip"}.get(text_holen(paket, "geraet"))
    nummer, ab = zahl_holen(paket, "nummer"), paket.get("ab")
    if (endung is None or nummer is None or not isinstance(ab, int) or isinstance(ab, bool)
            or not 0 <= ab < 2**24 or zu_oft(("update", ich), MAX_UPDATE)):
        return
    try:
        with open(UPDATE_ORDNER / f"{paket['geraet'].strip()}-{nummer}.{endung}", "rb") as f:
            f.seek(ab * UPDATE_STUECK)
            for nr in range(ab, ab + UPDATE_AUF_EINMAL):
                if not (daten := f.read(UPDATE_STUECK)):
                    break
                senden(ich, {"typ": "update_stueck", "nr": nr,
                             "daten": base64.b64encode(daten).decode()})
    except OSError:
        senden(ich, {"typ": "update_weg"})


async def putzen():
    """Loescht alle 15 Sekunden, was abgelaufen ist."""
    while True:
        try:
            abgelaufene_loeschen()
            # Auch die Zaehler fuer die Begrenzungen aufraeumen.
            jetzt = time.monotonic()
            for schluessel in [k for k, v in zeiten.items() if not v or jetzt - v[-1] > TAG]:
                del zeiten[schluessel]
        except (sqlite3.Error, OSError) as problem:
            print(f"!! Aufraeumen fehlgeschlagen: {problem}")
        await asyncio.sleep(15)


def konto_loeschen(ich, paket):
    freunde = freunde_von(ich)
    betroffen = [z[0] for z in abfrage(
        "SELECT an FROM anfragen WHERE von = ? UNION SELECT von FROM anfragen WHERE an = ?",
        ich, ich)]
    gruppen = [z[0] for z in abfrage("SELECT gruppe FROM mitglieder WHERE code = ?", ich)]
    for gruppe in gruppen:
        betroffen += mitglieder_von(gruppe)
    with db:
        for gruppe in gruppen:
            austreten(ich, gruppe)
        db.execute("DELETE FROM anfragen WHERE von = ? OR an = ?", (ich, ich))
        db.execute("DELETE FROM kontakte WHERE code = ? OR freund = ?", (ich, ich))
        db.execute("DELETE FROM briefe WHERE von = ? OR an = ?", (ich, ich))
        db.execute("DELETE FROM anhaenge WHERE von = ?", (ich,))
        db.execute("DELETE FROM abholer WHERE an = ?", (ich,))
        db.execute("DELETE FROM schluessel WHERE code = ?", (ich,))
        db.execute("DELETE FROM chefs WHERE code = ?", (ich,))
        db.execute("DELETE FROM blockiert WHERE wer = ? OR wen = ?", (ich, ich))
        db.execute("DELETE FROM sicherungen WHERE code = ?", (ich,))
        db.execute("DELETE FROM einladungen WHERE von = ?", (ich,))
        db.execute("DELETE FROM konten WHERE code = ?", (ich,))
    dateien_abgleichen()
    senden(ich, {"typ": "konto_geloescht"})
    for code in {*freunde, *betroffen}:
        liste_senden(code)
    melden("  Ein Konto wurde geloescht")


AKTIONEN = {
    "einladen": einladen,
    "anfrage": anfrage_stellen,
    "annehmen": anfrage_annehmen,
    "ablehnen": anfrage_loeschen,
    "entfernen": kontakt_entfernen,
    "blockieren": blockieren,
    "name": name_aendern,
    "sicherung": sicherung_merken,
    "gruppe_setzen": gruppe_setzen,
    "gruppe_beitreten": gruppe_beitreten,
    "gruppe_verlassen": gruppe_verlassen,
    "schluessel": schluessel_ablegen,
    "buendel": buendel_geben,
    "nachricht": nachricht_annehmen,
    "erhalten": nachricht_erhalten,
    "kuerzen": nachricht_kuerzen,
    "datei_neu": datei_anlegen,
    "datei_stueck": datei_stueck,
    "datei_holen": datei_holen,
    "datei_fertig": datei_fertig,
    "update_holen": update_holen,
    "konto_loeschen": konto_loeschen,
}


# --- Verbindungen --------------------------------------------------------
async def anmelden(verbindung):
    """Bearbeitet das erste Paket. Gibt den Code zurueck oder None."""
    async def ablehnen(text, art=""):
        await verbindung.send(json.dumps({"typ": "fehler", "text": text, "art": art}))

    try:
        roh = await asyncio.wait_for(verbindung.recv(), timeout=10)
    except asyncio.TimeoutError:
        return None
    paket = (paket_lesen(roh) or {}) if len(roh) <= 2000 else {}
    typ = paket.get("typ")
    geheim = text_holen(paket, "geheim")

    if typ == "registrieren":
        name = text_holen(paket, "name")
        identitaet = bytes_holen(paket, "identitaet", 33)
        reg_id = zahl_holen(paket, "reg_id")
        if not name_gut(name):
            await ablehnen(f"Der Name muss 1 bis {MAX_NAME} normale Zeichen haben.")
        elif not 32 <= len(geheim) <= 100 or identitaet is None or reg_id is None:
            await ablehnen("Ungueltige Anmeldung.")
        elif (einladung := einladung_finden(text_holen(paket, "einladung"))) is None:
            await ablehnen("Diese Einladung gilt nicht (mehr).")
        elif abfrage("SELECT COUNT(*) FROM konten")[0][0] >= MAX_KONTEN:
            await ablehnen("Der Server ist voll.")
        elif zu_oft("neues konto", MAX_NEUE_KONTEN):
            await ablehnen("Zu viele neue Konten. Warte bitte eine Minute.")
        else:
            code = code_aus_schluessel(identitaet)
            if name_von(code) is not None:
                await ablehnen("Dieses Konto gibt es schon.")
                return None
            fingerabdruck, chef = einladung
            with db:
                db.execute("DELETE FROM einladungen WHERE hash = ?", (fingerabdruck,))
                db.execute("INSERT INTO konten VALUES (?, ?, ?, ?, ?)",
                           (code, hash_von(geheim), name, text_holen(paket, "identitaet"), reg_id))
                if chef:
                    db.execute("INSERT INTO chefs VALUES (?)", (code,))
            melden("  Ein neues Konto wurde angelegt")
            await verbindung.send(json.dumps({"typ": "konto", "code": code}))
        return None  # Danach verbindet sich die App mit dem neuen Konto neu.

    if typ == "umziehen":
        code = text_holen(paket, "code")
        zeilen = abfrage("SELECT hash FROM sicherungen WHERE code = ?", code)
        if not zeilen or not hmac.compare_digest(
                zeilen[0][0], hash_von(text_holen(paket, "sicherung"))):
            await ablehnen("Diese Sicherung gilt nicht mehr. Es zaehlt nur die neueste.")
        elif not 32 <= len(geheim) <= 100:
            await ablehnen("Ungueltige Anmeldung.")
        else:
            with db:
                # Das alte Geraet kommt damit nicht mehr herein, und seine
                # Schluessel gibt niemand mehr heraus.
                db.execute("UPDATE konten SET geheim_hash = ? WHERE code = ?",
                           (hash_von(geheim), code))
                db.execute("DELETE FROM schluessel WHERE code = ?", (code,))
            if (alte := online.pop(code, None)) is not None:
                asyncio.create_task(alte.close(WOANDERS_ANGEMELDET, "umgezogen"))
            await verbindung.send(json.dumps(
                {"typ": "konto", "code": code, "name": name_von(code)}))
        return None

    if typ == "anmelden":
        code = text_holen(paket, "code")
        zeilen = abfrage("SELECT geheim_hash FROM konten WHERE code = ?", code)
        # compare_digest vergleicht immer gleich langsam. So verraet die
        # Dauer nicht, wie viel vom Geheimnis schon richtig war.
        if zeilen and hmac.compare_digest(zeilen[0][0], hash_von(geheim)):
            return code
        await ablehnen("Der Server kennt dieses Konto nicht.", art="konto")
        return None

    await ablehnen("Bitte zuerst anmelden.")
    return None


def herkunft(verbindung):
    """Die Adresse des Gegenuebers. Bei IPv6 gehoert jedem ein ganzer /64-Block."""
    adresse = ipaddress.ip_address(verbindung.remote_address[0].split("%")[0])
    if adresse.version == 6:
        return adresse.ipv4_mapped or ipaddress.ip_network((adresse, 64), strict=False)
    return adresse


async def verbindung_bearbeiten(verbindung):
    """Laeuft einmal fuer JEDES verbundene Handy."""
    code = None
    woher = herkunft(verbindung)
    if unbekannte[woher] >= MAX_UNBEKANNTE:
        return
    try:
        unbekannte[woher] += 1
        try:
            code = await anmelden(verbindung)
        finally:
            unbekannte[woher] -= 1
            if not unbekannte[woher]:
                del unbekannte[woher]
        if code is None:
            return

        alte = online.get(code)
        online[code] = verbindung
        if alte is not None:
            # Pro Konto nur eine Verbindung: Die neue gewinnt.
            asyncio.create_task(alte.close(WOANDERS_ANGEMELDET, "woanders angemeldet"))
        melden(f"+ {name_von(code)} ist da ({len(online)} online)")

        senden(code, {"typ": "willkommen", "name": name_von(code), "chef": darf_einladen(code)})
        liste_senden(code)
        vorrat_melden(code)
        briefkasten_leeren(code)
        update_melden(code)
        for freund in freunde_von(code):
            liste_senden(freund)

        async for roh in verbindung:
            if online.get(code) is not verbindung:
                break
            paket = paket_lesen(roh) or {}
            typ = paket.get("typ")
            aktion = AKTIONEN.get(typ) if isinstance(typ, str) else None
            if aktion is None:
                if isinstance(typ, str):  # eine neuere App
                    fehler(code, "Das kann der Server noch nicht. Er braucht ein Update.",
                           typ[:20])
                continue
            aktion(code, paket)
            if typ == "konto_loeschen":
                break
    except ConnectionClosed:
        pass  # Handy weg, z. B. WLAN aus. Das ist normal.
    finally:
        # Nur austragen, wenn wir nicht schon ersetzt wurden.
        if code is not None and online.get(code) is verbindung:
            del online[code]
            melden(f"- {name_von(code) or 'Geloeschtes Konto'} ist weg ({len(online)} online)")
            for freund in freunde_von(code):
                liste_senden(freund)


def eigene_adressen():
    """Sucht die IPv4-Adressen dieses PCs."""
    try:
        alle = socket.gethostbyname_ex(socket.gethostname())[2]
    except OSError:
        alle = []
    return [a for a in alle if not a.startswith(("127.", "169.254."))]


def einladung_zeigen(adresse, server_code, code):
    """Der ganze Text laesst sich in der App als "Server-Adresse" einfuegen."""
    text = f"fuchsbau://{adresse}/{server_code}/{code}"
    print(f"\n  {text}\n\nGilt einmal und {EINLADUNG_GILT // 86400} Tage. Am Handy scannen oder den Text kopieren:\n")
    if sys.stdout.isatty():
        try:
            segno.make(text).terminal(compact=True)
        except UnicodeError:
            print("  (Dieses Fenster kann keinen QR-Code anzeigen.)")


def befehl(art, adresse="127.0.0.1", zusatz=""):
    """--chef und --einladung. Der Server darf dabei weiterlaufen."""
    datenbank_oeffnen()
    _, server_code = tls_laden()
    if ":" not in adresse:
        adresse += f":{PORT}"
    chef = art == "--chef"
    if chef and zusatz == "neu":
        with db:
            db.execute("DELETE FROM chefs")
    if chef and abfrage("SELECT 1 FROM chefs"):
        print("\nEs gibt schon einen Chef. Er laedt in der App ein: Einstellungen, Freund einladen.")
        return
    print("\nDeine Einladung als Chef:" if chef else "\nEinladung:")
    einladung_zeigen(adresse, server_code, einladung_erzeugen(chef))


def sichern():
    """Schreibt Konten, Kontakte, Gruppen und den TLS-Schluessel als tar.gz in
    die Standardausgabe. Der Server darf dabei weiterlaufen.

    Nachrichten und Bilder kommen NICHT mit, denn die sollen sich ja loeschen.
    Auch die Einmal-Schluessel nicht: Davon waeren einige schon verbraucht. Die
    Apps schicken beim naechsten Verbinden von selbst neue."""
    if sys.stdout.isatty():
        raise SystemExit("Bitte in eine Datei umleiten: --sichern > sicherung.tar.gz")
    with tempfile.TemporaryDirectory() as ordner:
        kopie = Path(ordner) / "messenger.db"
        ziel = sqlite3.connect(kopie)
        with closing(sqlite3.connect(DATENBANK)) as quelle:
            quelle.backup(ziel)
        with ziel:
            for tabelle in ("briefe", "anhaenge", "abholer", "schluessel", "einladungen"):
                ziel.execute(f"DELETE FROM {tabelle}")
        ziel.execute("VACUUM")  # damit auch in der Datei nichts davon stehen bleibt
        anzahl = ziel.execute("SELECT COUNT(*) FROM konten").fetchone()[0]
        ziel.close()
        with tarfile.open(fileobj=sys.stdout.buffer, mode="w:gz") as archiv:
            archiv.add(kopie, "messenger.db")
            for name in TLS_DATEIEN:
                archiv.add(TLS_ORDNER / name, f"tls/{name}")
    print(f"Gesichert: {anzahl} Konten", file=sys.stderr)


def start_anzeigen(server_code):
    adressen = eigene_adressen()
    print("Fuchsbau Messenger - Server laeuft (TLS 1.3)\n")
    print(f"  Server-Code:          {server_code}\n")
    print(f"  App auf diesem PC:    127.0.0.1:{PORT}")
    print(f"  Android-Emulator:     10.0.2.2:{PORT}")
    for adresse in adressen:
        # Zu Hause beginnt die WLAN-Adresse fast immer mit 192.168.
        art = "Handy im WLAN:    " if adresse.startswith("192.168.") else "Anderes Netz:     "
        print(f"  {art}    {adresse}:{PORT}")
    wlan = [a for a in adressen if a.startswith("192.168.")] or adressen
    if wlan and sys.stdout.isatty() and not abfrage("SELECT 1 FROM chefs"):
        print("\nNoch hat niemand das Sagen. Leg damit dein Konto an:")
        einladung_zeigen(f"{wlan[0]}:{PORT}", server_code, einladung_erzeugen(chef=True))


async def main():
    datenbank_oeffnen()
    DATEI_ORDNER.mkdir(parents=True, exist_ok=True)
    dateien_abgleichen()
    tls, server_code = tls_laden()
    putzer = asyncio.create_task(putzen())
    # origins=[None]: Webseiten im Browser duerfen sich nicht verbinden.
    async with serve(
        verbindung_bearbeiten, HOST, PORT, ssl=tls, max_size=MAX_PAKET, origins=[None],
        # Ein schlafendes Handy antwortet langsam. Darum etwas Geduld.
        ping_interval=30, ping_timeout=60,
    ):
        start_anzeigen(server_code)
        print("\nBeenden mit Strg + C\n")
        await putzer  # laeuft fuer immer


if __name__ == "__main__":
    try:
        if sys.argv[1:2] in (["--chef"], ["--einladung"]):
            befehl(*sys.argv[1:4])
        elif sys.argv[1:] == ["--sichern"]:
            sichern()
        else:
            asyncio.run(main())
    except KeyboardInterrupt:
        print("\nServer beendet.")
    except OSError as problem:
        print(f"Start fehlgeschlagen: {problem}")
        print(f"Laeuft der Server vielleicht schon in einem anderen Fenster (Port {PORT})?")
