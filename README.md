# Fuchsbau Messenger

Eigener Messenger mit Flutter-App und Python-Server.

**Stand: Schritt 7 (Testversion).** Nachrichten sind Ende-zu-Ende-verschlüsselt
und löschen sich spätestens nach 24 Stunden. Die Verbindung zum Server läuft
nur noch über TLS 1.3.

## Starten

1. `server\server_starten.bat` doppelklicken. Dort steht die erste Einladung
   (Text und QR-Code).
2. App in Android Studio starten und die Einladung scannen oder einfügen
3. Optional: `server\test_freund_starten.bat` als zweiter Chat-Partner
4. Tests: `flutter test` (Berichte in `build\angriffe_*.txt`, Bilder aller
   Seiten in `build\bilder`)

## TLS und Server-Code

Der Server erzeugt beim ersten Start sein eigenes Zertifikat (`server\tls`).
Aus dem Zertifikat wird der Server-Code berechnet, genau wie der FUX-Code aus
deinem Schlüssel. Die App prüft ihn beim Anlegen des Kontos, merkt sich den
Fingerabdruck und spricht danach nur noch mit genau diesem Server.

Der Ordner `server\tls` ist geheim. Geht er verloren, bekommt der Server einen
neuen Code, und jeder muss ihn neu eintragen.

## Einladungen

Ohne Einladung gibt es kein Konto, sonst könnte sich im Internet jeder anmelden,
der den Server findet. Jede gilt einmal und 7 Tage. Zurzeit darf jeder mit Konto
weitere erstellen: Einstellungen → Freund einladen (höchstens 10 offene pro
Konto). Wer die allererste einlöst, ist der Chef.

Soll nur noch der Chef einladen dürfen, am Server `sudo systemctl edit
fuchsbau-chat` eingeben und zwischen die Kommentarzeilen oben schreiben:

    [Service]
    Environment=FUCHSBAU_EINLADEN=chef

Speichern, dann `sudo systemctl restart fuchsbau-chat`. Das bleibt auch nach
dem nächsten Hochladen so.

Der Server merkt sich von einer Einladung nur den Fingerabdruck.

## Gemieteter Server

1. `neue_version.bat` starten, damit es etwas zum Verteilen gibt
2. `hochladen.bat` starten. Es fragt beim ersten Mal nach dem SSH-Ziel und der
   Adresse, lädt alles hoch und richtet den Messenger ein. Am Ende steht dort
   deine Einladung als Chef.

Nach jeder neuen Version einfach beide noch einmal starten. Konten bleiben.

Der Messenger liegt am Server nur in `/opt/fuchsbau-chat`,
`/var/lib/fuchsbau-chat` und in seinem Dienst `fuchsbau-chat`. Er hat einen
eigenen Benutzer ohne Anmeldung, sieht vom Rest des Servers fast nichts und
darf höchstens 400 MB Arbeitsspeicher und 60 % eines Prozessorkerns benutzen.
Im Protokoll steht nicht, wer wann online war.

- Zustand ansehen: `systemctl status fuchsbau-chat`
- Chef-Handy verloren: `sudo bash einrichten.sh ADRESSE neu` macht jemand
  anderen zum Chef
- Restlos entfernen: `sudo bash /opt/fuchsbau-chat/entfernen.sh`

### Server sichern

`sichern.bat` starten. Die Datei liegt danach in
`fuchsbau_schluessel\server_sicherungen`. Sie enthält Konten, Kontakte, Gruppen
und den TLS-Schlüssel, aber KEINE Nachrichten und Bilder. Sie ist nicht
verschlüsselt: Wer sie hat, kann sich als der Server ausgeben.

Sinnvoll nach jedem Schwung neuer Leute. Wer nach der letzten Sicherung
dazugekommen ist, muss sich nach dem Zurückholen neu anmelden.

### Server zurückholen

1. Neuen Server mieten und die Adresse (DuckDNS) auf ihn zeigen lassen.
2. `fuchsbau_schluessel\server.txt` löschen, `hochladen.bat` starten und den
   neuen Server angeben. Die Einladung am Ende nicht benutzen.
3. Die neueste Sicherung hinaufkopieren (am PC, im Ordner mit den Sicherungen):

       scp chat-server-DATUM.tar.gz BENUTZER@SERVER:sicherung.tar.gz

4. Am Server der Reihe nach:

       sudo systemctl stop fuchsbau-chat
       sudo rm -rf /var/lib/fuchsbau-chat/messenger.db /var/lib/fuchsbau-chat/tls
       sudo tar -xzf sicherung.tar.gz -C /var/lib/fuchsbau-chat
       sudo chown -R fuchsbau-chat:fuchsbau-chat /var/lib/fuchsbau-chat
       sudo systemctl start fuchsbau-chat
       systemctl status fuchsbau-chat
       rm sicherung.tar.gz

Der Server-Code ist danach derselbe. Die Apps verbinden sich von selbst wieder,
wenn die Adresse gleich geblieben ist.

Grenzen: Wer den Server übernimmt, sieht Namen, Codes und wer mit wem schreibt,
aber keine Inhalte. Geht `/var/lib/fuchsbau-chat/tls` verloren, bekommt der
Server einen neuen Code.

Gegen Angriffe von außen: Der Server spricht nur TLS 1.3 und lässt nur Geräte
mit Konto oder gültiger Einladung herein. Von jeder Adresse nimmt er höchstens 50
Verbindungen an, 10 davon ohne Anmeldung. Wer 10 Sekunden lang nichts sagt,
fliegt hinaus. Gegen einen Angriff von tausenden Rechnern gleichzeitig hilft das
nicht, dafür ist der Anbieter des Servers zuständig.

## Benachrichtigungen

Ohne Google-Dienste: Die App bleibt unter Android mit einem kleinen Dienst im
Hintergrund verbunden. In der Meldung steht nie ein Name oder Text. Die
Dauermeldung „Fuchsbau wacht“ kann man in den Einstellungen der App ausblenden.

Auch wenn es eine neue Version gibt, meldet sich die App, und zwar so lange, bis
man sie einmal geöffnet hat.

Grenzen: Spart Android stark Akku, kommen Meldungen verspätet (Ausnahme in den
Einstellungen der App erlauben). Nach einem Neustart des Handys muss man die
App einmal öffnen. Unter Windows muss das Programm laufen (gern minimiert).

## Verschlüsselung

Die Mathematik kommt von `libsignal`, der Original-Bibliothek von Signal.

| Was | Verfahren |
|---|---|
| Sitzung beginnen | PQXDH (X25519 + Kyber-1024, schützt auch vor Quantencomputern) |
| Jede Nachricht | Double Ratchet, eigener Schlüssel pro Nachricht, AES-256 + HMAC-SHA256 |
| Tresor am Gerät | AES-256-GCM-SIV, Schlüssel im sicheren Speicher des Systems |
| FUX-Code | aus dem öffentlichen Schlüssel berechnet (PBKDF2, 20000 Runden) |

Regeln, die der Code einhält:

1. Es wird nie etwas unverschlüsselt gesendet, auch nicht bei Fehlern.
2. Ein Schlüssel wird nur angenommen, wenn er zum FUX-Code passt.
3. Erst speichern, dann senden oder anzeigen (`Tresor.transaktion`).

Was sie NICHT verbirgt: Der Server sieht Namen, Codes, Uhrzeiten, die
Löschfrist und wer mit wem schreibt. Und sie hilft nicht, wenn das Handy selbst verseucht ist.
Kein Fachmann hat dieses Projekt bisher geprüft.

## Datenschutz

Der Hinweis für die Nutzer steht in `lib/datenschutz_seite.dart` und ist auch
schon vor dem Anlegen eines Kontos lesbar. Speichert der Server etwas Neues,
schlägt ein Test an, bis es dort erklärt ist. Wer einen eigenen Server betreibt,
trägt dort sich selbst und seine E-Mail-Adresse ein.

## Lizenz

Der ganze Fuchsbau Messenger steht unter der AGPL-3.0 (siehe `LICENSE`), weil
der Verschlüsselungs-Teil `libsignal` darunter steht. Wer die App weitergibt,
muss den Empfängern auch den Quellcode zu genau dieser Version anbieten.

## Automatisch löschen

- Frist pro Chat: 24, 12, 8, 4, 1 Stunde oder nach dem Lesen. Sie wird
  verschlüsselt mitgeschickt und gilt auf beiden Geräten ab dem Absenden.
- Nach dem Lesen: weg, sobald man den Chat verlässt, spätestens nach 1 Minute.
  Liest sie niemand, nach 24 Stunden.
- Frist vergessen: eigene Nachrichten im Chat lange drücken (am PC Rechtsklick),
  dann oben auf die Uhr. Die neue Frist zählt ab jetzt, endet aber spätestens 24
  Stunden nach dem Absenden. Sie reist verschlüsselt zu allen Empfängern. Was
  noch nicht zugestellt ist, lässt sich nur verkürzen, und der Server löscht es
  dann auch früher. Versionen vor 0.11.0 behalten die alte Frist.
- Der Empfänger kürzt jede Frist auf höchstens 24 Stunden.
- Der Server hebt Geheimtext nur auf, bis er abgeholt ist.

Grenzen: Ein Foto vom Bildschirm kann niemand verhindern. Ist die App
geschlossen, löscht sie Abgelaufenes erst beim nächsten Start (angezeigt wird
es nie). Und Speicherchips können Reste gelöschter Dateien behalten. Die sind
aber verschlüsselt.

## Profilbilder

- Einstellungen → oben auf den eigenen Namen tippen.
- Das Bild wird auf 160 x 160 Bildpunkte verkleinert und wie eine Nachricht
  verschlüsselt an jeden Kontakt geschickt. Am Server liegt es nie.
- Es löscht sich nicht nach 24 Stunden, sondern bleibt bei den Kontakten, bis
  man es ändert oder entfernt, oder bis der Kontakt entfernt wird.
- In groß sieht man es, wenn man im Chat oben auf den Namen tippt, in Gruppen auf
  den Namen über einer Nachricht oder in der Mitgliederliste.
- Nur wen man selbst angefragt oder angenommen hat, bekommt es. In Gruppen
  sehen es nur die eigenen Kontakte.

Der Server sieht: dass etwas Kleines an alle Kontakte geht.

## Status

Einstellungen → Status: online, abwesend oder nicht stören, dazu ein Text mit
höchstens 60 Zeichen. Er reist wie das Profilbild verschlüsselt zu den
Kontakten und bleibt, bis man ihn ändert. Bei „nicht stören“ meldet die eigene
App keine neuen Nachrichten.

Der Server sieht: dass etwas Kleines an alle Kontakte geht. Ob jemand verbunden
ist, weiß er immer.

## Namen ändern

Einstellungen → eigener Name eintippen und auf den Haken tippen. Höchstens 5-mal
am Tag. Bei den Kontakten steht
24 Stunden lang im Chat „Alt heißt jetzt Neu“, damit sich niemand unbemerkt als
jemand anderer ausgeben kann. Der FUX-Code bleibt gleich.

## Blockieren

- Im Chat oben rechts oder lange auf einen Kontakt drücken. Aufheben:
  Einstellungen → Blockierte Kontakte.
- Der andere erfährt nichts davon: Seine Nachrichten bleiben auf „beim Server“
  stehen, und er sieht dich nur noch offline.
- Der Server verwirft die Nachrichten. Die App tut es zusätzlich selbst, falls
  er sich nicht daran hält.
- In gemeinsamen Gruppen liest man sich weiterhin.

## Konto sichern und umziehen

Einstellungen → Konto sichern. Die Datei ist mit AES-256-GCM-SIV verschlüsselt.
Das Passwort (24 zufällige Zeichen, rund 118 Bit) denkt sich die App aus, weil
man die Datei sonst in Ruhe durchprobieren könnte.

- Drin: Schlüssel, Name, Server, Gruppen, Profilbilder, Einstellungen.
- Nicht drin: Chats und laufende Sitzungen. Mit einer alten Sitzung würden
  Nachrichten-Schlüssel doppelt benutzt. Das neue Gerät beginnt darum neue.
- Es gilt immer nur die neueste Sicherung. Der Server kennt davon nur einen
  Fingerabdruck.
- Beim Zurückholen wird das alte Gerät abgemeldet. Die Sicherheitsnummern
  bleiben gleich.

Grenzen: Wer Datei UND Passwort hat, hat das Konto. Nachrichten, die während des
Umzugs unterwegs sind, gehen verloren. Gruppen, die man nach der Sicherung
angelegt hat, werden aufgelöst.

## Zwei Geräte

Einstellungen → Zweites Gerät. Ein Konto kann auf zwei Geräten gleichzeitig
laufen, zum Beispiel Handy und PC. Das Vorbild ist Signal.

- Beide haben denselben geheimen Schlüssel, also auch denselben Code und
  dieselben Sicherheitsnummern. Die Sitzungen hat jedes für sich. Freunde
  verschlüsseln darum für jedes Gerät einzeln.
- Koppeln: Das neue Gerät denkt sich ein Passwort aus (24 Zeichen, rund 118 Bit)
  und zeigt es an. Man scannt es mit dem ersten oder tippt es ab. Damit
  verschlüsselt reist das Konto über den Server. Der sieht das Passwort nie.
- Nur das erste Gerät kann koppeln, und nur, wenn man es dort selbst bestätigt.
- Beim Koppeln kommen die Chats der letzten 24 Stunden mit (höchstens 50
  Anhänge). Danach gleichen sich Gelesenes, Löschfristen, Gruppen, Blockliste,
  Profilbild und Status ab, alles Ende-zu-Ende-verschlüsselt.
- Eigene Sticker, App-Sperre und Benachrichtigungen gelten nur für ein Gerät.
- Abmelden geht von beiden aus. Das zweite Gerät löscht dann alles, was es hat.
  Nach einem Umzug mit einer Sicherung ist es auch abgemeldet.
- War ein Gerät länger als 20 Stunden aus, holt es den Stand vom anderen.
- Freunde mit einer Version vor 0.11.5 schreiben nur an das erste Gerät. Vom
  zweiten aus geht es zu ihnen noch nicht.

Grenzen: Wer das zweite Gerät knackt, bevor es gelöscht ist, hat den geheimen
Schlüssel. Dann hilft auch Abmelden nicht, sondern nur ein neues Konto. Und wer
den Koppel-Code eines Fremden scannt, schenkt ihm sein Konto.

Der Server sieht: dass ein Konto zwei Geräte hat und welches gerade schreibt.

War ein Gerät länger aus, schickt der Server zuerst alles vom eigenen anderen Gerät
und danach die Nachrichten der Freunde. Darum sortiert die App mit zwei Geräten nach
der Zeit, zu der etwas geschrieben wurde. Kommt „schon gelesen“ vor der Nachricht an,
merkt sie sich das bis zu 24 Stunden. Ein dort angesehenes Bild taucht dann gar nicht
mehr auf.

## Bilder

- Originalqualität: Das Bild wird nie neu komprimiert. Entfernt werden nur
  versteckte Daten (GPS-Ort, Uhrzeit, Handymodell, angehängte Videos).
- Das Farbprofil schreibt die App neu (`lib/farbprofil.dart`). Darin bleiben nur
  Zahlen für Farben, kein Text und kein Platz für andere Daten.
- JPG, PNG und WebP bis 50 MB.
- „Foto aufnehmen“ (Android) öffnet ein eigenes Kamerafenster. Das Foto geht nur
  durch den Arbeitsspeicher: Es landet nicht in der Galerie, und keine andere
  App bekommt es zu sehen. Die Kamera ist nur an, solange das Fenster offen ist.
- Jedes Bild hat einen eigenen Schlüssel (AES-256). Der steht nur in der Ende-
  zu-Ende-verschlüsselten Nachricht. Am Server liegt nur Zufallsmüll.
- Die verschlüsselte Datei reist in Stücken von 40 KB. Reißt die Verbindung ab,
  geht es beim letzten Stück weiter.
- Der Empfänger sieht ein Bild nur einmal, für 10 Sekunden. Schließt er es,
  ist es sofort weg, samt Text und samt der Kopie beim Absender. In einer Gruppe
  verschwindet sie beim Absender, wenn es alle angesehen haben.
- Öffnet es niemand, gilt die Löschfrist des Chats. Am Server ist das Bild weg,
  sobald es abgeholt wurde.

Der Server sieht: dass ein Bild kommt und ungefähr, wie groß es ist.

## Videos

- Büroklammer → Video. MP4 und MOV mit H.264 oder H.265 und AAC-Ton, fertig
  höchstens 200 MB. Vorher kann man kürzen, verkleinern und ansehen.
- Kamera → Video aufnehmen (Android ab 11, `FilmKamera.kt`): Full HD mit 30 Bildern
  pro Sekunde, H.264, höchstens 195 MB, also etwa 2 Minuten. Die Aufnahme liegt
  nur im Arbeitsspeicher und nicht in der Galerie. Kommt etwas dazwischen, endet
  sie, und das bisher Gefilmte bleibt. Erst wenn Android die App ganz beendet, ist
  es weg. Das Mikrofon ist nur an, solange die Aufnahme läuft.
- Versteckte Daten (`lib/mp4.dart`): Die App liest nur, wo jedes Bild und jedes
  Stück Ton liegt, und baut daraus eine ganz neue Datei. Ort, Datum, Handymodell,
  Titel und eigene GPS-Spuren kommen darin nicht vor. Auch aus den Bildern selbst
  fliegen freie Texte. Bild und Ton werden dabei nicht neu komprimiert.
- Kürzen: Der Anfang springt zu einer Stelle, an der ein Video beginnen kann.
  Sonst müssten die weggeschnittenen Bilder davor versteckt mitkommen.
- Verkleinern macht das Gerät selbst, ohne fremde Bibliothek: Android ab 11 mit
  `Verkleinerer.kt`, Windows mit `film.cpp`. Heraus kommt H.264 ohne HDR. Das
  Ergebnis liegt nur im Arbeitsspeicher.
- Empfangen: Ein Video wird erst nach dem Antippen geladen. Vor dem Abspielen
  baut die App es noch einmal neu auf, falls der Absender eine veränderte App hat.
- Abspielen: Das Auspacken übernehmen eigene, abgeschottete Prozesse (Android:
  MediaPlayer, Windows: WebView2). Sie bekommen keine Datei, sondern Stück für
  Stück entschlüsselte Daten.
- Nach dem Ansehen bleiben 5 Minuten und die Länge des Videos, oder bis man den
  Chat verlässt. Der Absender verliert seine Kopie sofort.
- Am Server: höchstens 2 GB wartend pro Person. Ein Teil des Platzes bleibt immer
  für Bilder und kleine Dateien frei.

Grenzen: Ohne die „HEVC-Videoerweiterungen“ von Microsoft spielt ein PC kein
H.265. Im Ton selbst könnte ein Spezialprogramm noch etwas verstecken, zum
Beispiel ein Wasserzeichen. Und wer oder was im Bild zu sehen ist, bleibt zu sehen.

Der Server sieht: dass etwas kommt und wie groß es ist.

## Sprachnachrichten

- Unkomprimiert: 48000 Messwerte pro Sekunde, 16 Bit. Höchstens 5 Minuten, das
  sind knapp 29 MB (etwa 6 MB pro Minute).
- Die Aufnahme liegt nur im Arbeitsspeicher, nie unverschlüsselt auf der
  Festplatte. Danach geht sie denselben Weg wie ein Bild.
- Das Mikrofon ist nur an, solange man die Aufnahme-Leiste sieht. Geht die App
  am Handy in den Hintergrund, hört die Aufnahme auf.
- „Nach dem Lesen“ heißt hier: nach dem Anhören.

Der Server sieht ungefähr, wie lang eine Sprachnachricht ist.

## Anrufe

Chat öffnen → Hörer. Nur mit geprüften Kontakten, nicht in Gruppen.

- Anklingeln, Annehmen und Auflegen sind normale Ende-zu-Ende-verschlüsselte
  Nachrichten. Beide Geräte würfeln dabei je 32 Byte. Daraus entstehen Schlüssel
  nur für dieses Gespräch, für jede Richtung einer (`lib/krypto/anruf_schluessel.dart`).
  Sie liegen nur im Arbeitsspeicher.
- Jedes Paket ist genau 348 Bytes groß und enthält 40 Millisekunden Ton. Es geht
  im selben Takt weiter, wenn niemand spricht oder das Mikrofon stumm ist. Darum
  drückt `lib/adpcm.dart` jeden Messwert auf immer genau 4 Bit zusammen.
  Verfahren, die Stille kleiner machen, würden verraten, wer wann spricht.
- Jedes Paket hat eine Nummer und ein Siegel. Gefälschte, wiederholte und
  vertauschte Pakete sind nicht zu hören.
- Der Ton läuft über eine eigene Verbindung zum Server, nie direkt zum anderen.
  So erfährt keiner die IP-Adresse des anderen.
- Das Mikrofon geht erst an, wenn der Angerufene auf „Annehmen“ tippt. Ohne Netz
  wartet das Gespräch 20 Sekunden, bevor es auflegt.
- Rund 14 KB pro Sekunde in jede Richtung, das sind etwa 100 MB pro Stunde.

Der Server sieht: dass zwei Verbindungen gleich große Pakete tauschen und wie
lange. Auf dieser Leitung meldet sich niemand mit seinem Code an, und der Server
schreibt nichts auf. Wer den Server aber übernimmt, kann an IP-Adresse und
Uhrzeit erraten, wer mit wem telefoniert. Den Ton hört auch er nicht.

## Sticker

- Smiley-Auswahl → zweiter Reiter. Aus jedem JPG, PNG oder WebP wird ein PNG mit
  höchstens 384 x 384 Bildpunkten. Animationen gehen nicht, nur ihr erstes Bild.
- Höchstens 60 pro Gerät. Sie liegen verschlüsselt auf der Festplatte und sind
  bei „Konto sichern“ NICHT dabei.
- Verschickt gehen sie denselben Weg wie ein Bild, löschen sich aber nach der
  Frist des Chats. Weil man sie sofort sieht, nimmt die App nur kleine PNG an.
- Versionen vor 0.11.3 zeigen stattdessen einen kurzen Text.

Der Server sieht: dass etwas in der Größe eines kleinen Bildes kommt.

## Dokumente

- PDF, Word (.docx) und Excel (.xlsx) bis 20 MB. Sie gehen denselben Weg wie ein Bild, der
  Dateiname steht nur in der verschlüsselten Nachricht.
- `lib/dokument.dart` prüft vor dem Senden und beim Empfänger noch einmal vor dem
  Speichern, denn der Absender könnte eine veränderte App haben.
- PDF (`lib/pdf_pruefen.dart`): keine Skripte, keine Programmstarts, keine
  versteckten Dateien, Medien oder Verweise auf andere Dateien. Auch nicht in
  gepackten Objektströmen oder in Schreibweisen wie `/J#61vaScript`.
- Word und Excel (`lib/office_pruefen.dart`): keine Makros, ActiveX, eingebetteten Dateien,
  fremden Vorlagen, Bilder aus dem Internet und keine Feldbefehle wie DDE. Das
  ZIP muss lückenlos sein, das XML gewöhnlich.
- Excel: dazu keine Verbindungen zu anderen Dateien oder Datenbanken und keine
  Formeln, die Programme starten oder etwas aus dem Internet holen.
- Links dürfen nur ins Internet, zu Mail-Adressen und Telefonnummern führen.
- Was sich nicht prüfen lässt (Passwort, unbekannter Aufbau), wird abgelehnt.
- Gespeicherte Dateien löschen sich nicht mehr von selbst. Unter Windows bekommen
  fremde die Markierung „aus dem Internet“: Word öffnet sie geschützt.
- Versionen vor 0.11.4 zeigen stattdessen einen kurzen Text. Bei Excel melden
  Versionen vor 0.11.5 eine ungültige Nachricht.

Grenzen: Das ist kein Virenscanner. Gegen einen Fehler im PDF-Programm, in
Word oder in Excel selbst (zum Beispiel beim Zeichnen eines kaputten Bildes) hilft die Prüfung
nicht. Autor und Bearbeitungszeit bleiben im Dokument. Ein harmlos aussehender
Link kann immer noch auf eine Betrugsseite führen.

Der Server sieht: dass etwas kommt und ungefähr, wie groß es ist.

## Antworten

In der Nachricht steht nur die Nummer der anderen, nicht noch einmal ihr Text.
Sonst würde er im Zitat seine Löschfrist überleben. Hat sie sich schon gelöscht,
steht das auch im Zitat. Der Server sieht nicht, was eine Antwort ist.

## Smileys

- Die eigenen sind selbst gezeichnet (`smileys/*.svg`) und liegen als Bilder in
  `assets/smileys` (216 x 216, PNG). In der Nachricht steht nur der Name, zum
  Beispiel `:revolver:`. Man kann ihn auch von Hand tippen.
- Ältere Versionen zeigen einen Smiley, den sie nicht kennen, als Wort.
- Neuer Smiley: Bild in `assets/smileys` und Zeichnung in `smileys` legen,
  dann den Namen in `lib/smileys.dart` eintragen.
- Die gewöhnlichen Emojis zeichnet das Gerät selbst.

Der Server sieht davon nichts, denn die Namen stehen im verschlüsselten Text.

## Links

- Jeden Link mit `https://`, `http://` oder `www.` kann man antippen. Vorher
  zeigt die App, zu welcher Seite er wirklich führt, und warnt bei einer
  Adresse ohne Verschlüsselung, aus Nummern oder mit besonderen Buchstaben.
- Geöffnet wird er im Browser des Geräts, nie in der App. Android und Windows
  prüfen noch einmal, dass es eine Webseite ist und kein Programm.
- „Link kopieren“ ist die einzige Ausnahme: Anderen Text aus dem Chat kann man
  nicht kopieren.
- Tricks wie `https://bank.at@boese.ru` lassen sich nicht antippen.
- Vor dem Senden fallen Kennungen zum Verfolgen weg (`utm_…`, `fbclid`, …).

Grenzen: Ob eine Seite harmlos ist, kann die App nicht wissen. Die Seite sieht
deine IP-Adresse, und der Browser merkt sich den Besuch.

## Reihenfolge der Chats

Unter „Aktuell“ stehen oben alle Chats, in denen gerade etwas steht: zuerst mit
Ungelesenem, dann die neuesten. Das rechnet die App aus den Nachrichten, die
ohnehin da sind. Gespeichert oder verschickt wird dafür nichts. Hat sich alles
gelöscht, verrät auch die Reihenfolge nicht mehr, mit wem man geschrieben hat.

## Farben

Sechs Farbschemen stehen in `lib/farben.dart` (`Farbschema`). Ein weiteres
braucht nur dort einen neuen Eintrag. Ein Test prüft, dass man auf jedem alles
gut lesen kann.

## Sprache

Deutsch und Englisch. Normal gilt die Sprache des Geräts, und alles außer Deutsch
bekommt Englisch. In den Einstellungen kann man sie fest wählen. Das bleibt auf dem
Gerät, der Server erfährt es nicht.

Im Code steht der deutsche Text: `tr('Nach {1}', [zeit])`. Die Übersetzungen stehen
alle in `lib/englisch.dart`. Für eine weitere Sprache braucht es noch so eine Liste
und einen Eintrag in `lib/sprache.dart`. `test/sprache_test.dart` merkt, wenn ein
Text fehlt. Was Android und Windows selbst anzeigen, steht direkt dort in beiden
Sprachen (`Sprache.kt`, `utils.h`).

## Gruppen

- Höchstens 20 Mitglieder. Wer sie anlegt, ist der Chef: Nur er kann einladen,
  entfernen und die Gruppe umbenennen (ⓘ im Chat, dann der Stift). Der neue Name
  steht 24 Stunden lang als Hinweis im Chat. Löst er sie auf, ist sie bei allen weg.
- Einladen kann man nur Kontakte, und jeder muss erst zustimmen.
- Jede Nachricht wird für jedes Mitglied einzeln verschlüsselt, mit derselben
  Verschlüsselung wie im normalen Chat. Wer entfernt wird, bekommt darum sofort
  nichts Neues mehr. Bilder und Aufnahmen werden trotzdem nur einmal
  hochgeladen, nur ihr Schlüssel geht an jeden einzeln.
- Die Mitgliederliste kommt verschlüsselt vom Chef. Der Server kann niemanden
  heimlich dazusetzen und keinen falschen Schlüssel unterschieben.
- „Nach dem Lesen“: Beim Absender verschwindet sie, wenn alle gelesen haben.
- Mitglieder dürfen sich in der Gruppe schreiben, ohne Kontakte zu sein. Ein
  „~“ vor dem Namen heißt: nicht in deinen Kontakten.

Grenzen: Der Server sieht, welche Codes in einer Gruppe sind, aber nicht ihren
Namen. Alle Mitglieder sehen gegenseitig ihre Codes. Dem Chef muss man
vertrauen, denn er bestimmt die Liste. Wer entfernt wird, behält, was er schon
hat, bis es sich löscht.

## App-Sperre

Einschalten in den Einstellungen. Die App fragt dann beim Start und immer, wenn
man länger als 30 Sekunden weg war, nach Gesicht, Fingerabdruck oder der PIN des
Geräts (Windows: „Windows Hello“). Das prüft das System, die App sieht nur Ja
oder Nein. Gesperrt kommen Nachrichten weiter an, gelten aber nicht als gelesen.

Grenzen: Wer die PIN des Geräts kennt, kommt auch in die App. Und die Sperre ist
eine Tür vor der App, keine zusätzliche Verschlüsselung. Verschlüsselt ist der
Tresor ohnehin immer.

## Schutz vor Screenshots

Unter Android sind Screenshots gesperrt, und in der App-Übersicht bleibt die
App leer. Unter Windows ist sie auf Screenshots, Aufnahmen und beim Teilen des
Bildschirms nur schwarz. Das übernimmt das Betriebssystem (Android: `FLAG_SECURE` in
`MainActivity.kt`, Windows: `SetWindowDisplayAffinity` in `flutter_window.cpp`).

Grenzen: Ein Foto mit einem zweiten Handy kann niemand verhindern. Und wer sich
selbst eine veränderte App baut oder ein manipuliertes Handy benutzt, kann den
Schutz abschalten. Er hilft also nur bei Leuten, die sich an die normale App
halten.

## YouTube, TikTok, Facebook und Instagram

- Steht ein YouTube-Link in einer Nachricht, erscheint darunter „Video
  ansehen“. Vor dem Antippen wird nichts geladen, auch kein Vorschaubild.
- YouTube hängt an geteilte Links eine Kennung (`?si=…`), an der es das Konto
  erkennen kann. Die App entfernt sie vor dem Senden, zusammen mit allem, was
  man zum Ansehen nicht braucht (`link.dart`).
- Übernommen wird nur die Nummer des Videos. Die Seite mit dem Player baut die
  App selbst.
- Das Video läuft in einem abgeschotteten Fenster: eigener Prozess, keine
  Cookies, kein Verlauf, keine Downloads, und Links aus dem Player heraus sind
  gesperrt.
- Android: Fehlt das Internet, lädt das Video 15 Sekunden lang nicht, hängt die
  Webseite oder stürzt sie ab, steht das da, mit „Nochmal“. Verlässt man das Fenster, wird es beendet
  und gibt seinen Speicher frei.
- Windows benutzt dafür WebView2 von Microsoft. Ab Windows 11 ist es dabei.

TikTok, Facebook und Instagram funktionieren genauso (`tiktok.dart`,
`meta.dart`, `link.dart`). Einen Unterschied gibt es: Der Teilen-Knopf dort
erzeugt oft Kurzlinks (`vm.tiktok.com/…`, `facebook.com/share/r/…`, `fb.watch/…`),
und die sind für jedes Teilen anders. Der Dienst kann also sehen, von wem sie
stammen. Darum fragt die App VOR dem Senden bei ihm nach, wohin der Link führt,
und verschickt nur die saubere Adresse des Videos. Antwortet er nicht, geht der
Link so hinaus, wie er war, und die App sagt es dazu.

- Facebook und Instagram: nur öffentliche Videos. Manche Reels gibt Instagram
  nur auf der eigenen Seite frei. Dann steht das im Player.

Grenzen: Beim Abspielen sieht der Dienst deine IP-Adresse, welches Video du
ansiehst und dass es aus dieser App kommt. Dein Server erfährt nichts davon.
Manche Videos sperrt YouTube für fremde Apps.

## Neue Versionen und Updates

Zuerst oben in `assets\neues.txt` und auf Englisch in `assets\neues_englisch.txt`
eintragen, was sich geändert hat (die erste
Zeile ist die neue Versionsnummer, zum Beispiel `# 0.10.7`). Das sehen alle vor
und einmal nach dem Update. Dann `neue_version.bat` doppelklicken und warten.
Danach liegen beide Fassungen unterschrieben in `server\updates`, und jede
verbundene App bietet sie an.

Beim ersten Mal entsteht neben dem Projekt der Ordner `fuchsbau_schluessel`.
**Er ist geheim und unersetzlich: Kopiere ihn auf einen USB-Stick.** Ohne ihn
kann es für die Apps deiner Freunde nie wieder ein Update geben.

- Die Angaben zum Update sind unterschrieben, samt Prüfsumme der Dateien. Der
  Schlüssel dafür liegt nie am Server. Ein gehackter Server kann ein Update
  verschweigen, aber kein falsches verteilen und keine alte Version unterschieben.
- Android prüft zusätzlich, ob der App-Schlüssel derselbe ist, und fragt nach.
  Beim ersten Mal muss man „Aus dieser Quelle zulassen“ einschalten.
- Google Play Protect kennt die App nicht und möchte sie hochladen und prüfen.
  „Weitere Details“ → „Ohne Scan installieren“ geht auch.
- Unter Windows kopiert sich die neue Version an die Stelle der alten. Andere
  Dateien im selben Ordner bleiben unberührt.
- Apps aus Android Studio suchen nicht nach Updates.

Grenzen: Wer deinen PC übernimmt, hat auch die Schlüssel. Windows warnt beim
ersten Start („Der Computer wurde geschützt“), weil das Programm keine bezahlte
Unterschrift hat.

## Pakete zwischen App und Server (JSON über WebSocket mit TLS)

| Richtung | Paket |
|---|---|
| App → Server | `registrieren` (einladung, name, geheim, identitaet, reg_id) → `konto` (code) |
| App → Server | `anmelden` (Gerät als code, geheim, zweite) → `willkommen` (chef) |
| App → Server | `koppeln` (id) statt `anmelden` → `konto` (inhalt) |
| App → Server | `geraet_koppeln` (id, geheim, reg_id, inhalt) → `gekoppelt` |
| App → Server | `geraet_abmelden` → `geraet_weg` und `abgemeldet` |
| App → Server | `einladen` → `einladung` (code) |
| App → Server | `anfrage`, `annehmen`, `ablehnen`, `entfernen` (code) |
| App → Server | `name` (name) → `name`; `blockieren` (code, an) |
| App → Server | `sicherung` (geheim) → `sicherung_ok` |
| App → Server | `umziehen` (code, sicherung, geheim) statt `anmelden` → `konto` (code, name) |
| App → Server | `gruppe_setzen` (id, nr, mitglieder), nur vom Chef |
| App → Server | `gruppe_beitreten`, `gruppe_verlassen` (id) |
| App → Server | `schluessel` (neue öffentliche Schlüssel) |
| App → Server | `buendel` (code) → `buendel` (Schlüssel zum Sitzungsbeginn) |
| App → Server | `nachricht` (an, id, art, inhalt, frist) → `angenommen` / `abgelehnt` |
| App → Server | `erhalten` (nr) → Absender bekommt `zugestellt` |
| App → Server | `konto_loeschen` → `konto_geloescht` |
| App → Server | `datei_neu` (id, an, stuecke, frist) → `datei_ok` (ab) / `datei_abgelehnt` |
| App → Server | `datei_stueck` (id, nr, daten) → `datei_ok` (ab) |
| App → Server | `datei_holen` (von, id, ab) → bis zu 8 `datei_stueck` / `datei_weg` |
| App → Server | `datei_fertig` (von, id): Haben es alle, löscht der Server die Datei |
| App → Server | `update_holen` (geraet, nummer, ab) → bis zu 4 `update_stueck` / `update_weg` |
| App → Server | `anruf_karte` → `anruf_karte` (karte), gilt einmal und 30 Sekunden |
| App → Server | `gespraech` (id, seite, karte) statt `anmelden`, danach nur noch Ton |
| Server → App | `update` (angaben, unterschrift): neueste Version |
| Server → App | `liste` (kontakte, anfragen, gesendet, gruppen, blockiert), `vorrat`, `fehler` |
| Server → App | `wartend` (ids): was von mir noch nicht abgeholt ist |
| Server → App | `nachricht` (nr, von, art, inhalt) |

Wer ein Konto hat, aber eine veränderte App benutzt, kann den Server nicht
überlasten: Liest er nicht, was er bestellt, wartet der Server mit der nächsten
Bitte, und kleine Änderungen sind auf 200 pro Minute begrenzt.

Die Python-Pakete stehen mit Prüfsumme in `server/requirements.txt`. Neue
Fassungen holt man über `requirements.in`, wie es dort oben steht.

## Fahrplan

- [x] 1. Testnachrichten zwischen App und Server
- [x] 2. Einladungscodes, QR-Scan, Kontaktanfragen
- [x] 3. Ende-zu-Ende-Verschlüsselung und Sicherheitsnummer
- [x] 4. Löschfristen (24, 12, 8, 4, 1 Stunde oder nach dem Lesen)
- [x] 5a. Design, Benachrichtigungen, TLS
- [x] 5b. Umzug auf den gemieteten Server
- [x] 6a. Bilder
- [x] 6b. Sprachnachrichten
- [x] 6c. Gruppen
- [x] 6d. Schutz vor Screenshots
- [x] 6g. Antworten, PDF, Word und Excel
- [x] 6h. Zwei Geräte mit demselben Konto
- [x] 6i. Sprachanrufe
- [x] 6f. YouTube-Links in der App abspielen
- [x] 6e. Videos versenden
- [x] 7. Fester Schlüssel für die App und Update-Funktion
