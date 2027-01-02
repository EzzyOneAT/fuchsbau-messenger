// Startet alle Tests mit EINEM Klick: auf den grünen Doppelpfeil unten.
// Nur oberflaeche_test.dart muss einzeln laufen: Oberflächen-Tests schalten
// das echte Netz ab, und das brauchen die Server-Tests.
// Die Berichte liegen danach in build\angriffe_*.txt.
import 'package:flutter_test/flutter_test.dart';

import 'angriffe_test.dart' as angriffe;
import 'anruf_test.dart' as anrufe;
import 'antworten_test.dart' as antworten;
import 'bild_saeubern_test.dart' as bilder;
import 'boeser_server_test.dart' as server;
import 'dokument_test.dart' as dokument;
import 'gruppen_test.dart' as gruppen;
import 'hilfsfunktionen_test.dart' as hilfe;
import 'loeschen_test.dart' as loeschen;
import 'profilbilder_test.dart' as profil;
import 'sicherung_test.dart' as sicherung;
import 'smileys_test.dart' as smileys;
import 'sprache_test.dart' as sprache;
import 'status_test.dart' as status;
import 'sticker_test.dart' as sticker;
import 'update_test.dart' as update;
import 'video_test.dart' as video;

void main() {
  group('Alle Tests', () {
    group('Hilfsfunktionen', hilfe.main);
    group('Bilder säubern', bilder.main);
    group('Angriffe auf die Verschlüsselung', angriffe.main);
    group('Automatisch löschen', loeschen.main);
    group('Gruppen', gruppen.main);
    group('Profilbilder', profil.main);
    group('Sprache', sprache.main);
    group('Status', status.main);
    group('Smileys', smileys.main);
    group('Sticker', sticker.main);
    group('Dokumente', dokument.main);
    group('Videos', video.main);
    group('Antworten', antworten.main);
    group('Anrufe', anrufe.main);
    group('Sicherung', sicherung.main);
    group('Updates', update.main);
    group('Böser Server', server.main);
  });
}
