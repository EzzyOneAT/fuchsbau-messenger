import 'dart:async';
import 'dart:io';

// Säubert Links, bevor sie das Gerät verlassen. Ohne Flutter, weil auch der
// Testfuchs das benutzt.

String linksKuerzen(String text) => tiktokKuerzen(youtubeKuerzen(text));

/// YouTube hängt an geteilte Links eine Kennung („?si=…“). Daran kann es
/// erkennen, von welchem Konto der Link stammt. Darum bleibt hier nur übrig,
/// was man zum Ansehen braucht. Alles andere fällt weg, auch Unbekanntes.
String youtubeKuerzen(String text) => text.replaceAllMapped(_link, (m) {
      final adresse = m[1]!;
      final ganz = m[2]!;
      // Ein Punkt oder eine Klammer am Ende gehört zum Satz, nicht zum Link.
      final anhang = ganz.replaceFirst(_satzzeichen, '');
      final playlist = adresse.toLowerCase().contains('/playlist');
      final bleibt = [
        for (final teil in anhang.split(RegExp('[?&#;]')))
          if (_zumAnsehen.hasMatch(teil) ||
              (playlist && _playlist.hasMatch(teil)))
            teil,
      ];
      return '$adresse${bleibt.isEmpty ? '' : '?${bleibt.join('&')}'}'
          '${ganz.substring(anhang.length)}';
    });

final _link = RegExp(
  r'(?<![\w.-])((?:https?://)?(?:[\w-]+\.)*'
  r'(?:youtube(?:-nocookie)?\.(?:com|[a-z]{2}|com?\.[a-z]{2})|youtu\.be)\.?(?::\d+)?'
  r'/[^\s?&#;<>"]*)'
  r'([?&#;][!-~]*)',
  caseSensitive: false,
);
final _satzzeichen = RegExp('[^A-Za-z0-9_=-]+\$');
final _zumAnsehen =
    RegExp(r'^(?:v=[A-Za-z0-9_-]{11}|(?:t|start)=\d{1,5}(?:h|m|s|\d)*)$');
final _playlist = RegExp(r'^list=[A-Za-z0-9_-]{1,64}$');

/// Der Link zu einem TikTok-Video: von wem, Nummer, Rest.
final tiktokLink = RegExp(
  r'(?<![\w.@/-])(?:https?://)?(?:(?:www|m)\.)?tiktok\.com/'
  r'(?:@([\w.-]{0,40})/(?:video|photo)|(?:share/)?video|player/v1)/'
  r'(\d{15,22})(?!\d)([^\s<>"]*)',
  caseSensitive: false,
);

// Das kommt beim Teilen aus der TikTok-App heraus.
final _kurzlink = RegExp(
  r'(?<![\w.@/-])(?:https?://)?'
  r'(?:(?:vm|vt)\.tiktok\.com/|(?:(?:www|m)\.)?tiktok\.com/t/)'
  r'([A-Za-z0-9]{5,20})(?![A-Za-z0-9])/?(?:\?[^\s<>"]*)?',
  caseSensitive: false,
);

/// TikTok hängt an geteilte Links Kennungen („?_t=…“). Es bleibt nur übrig,
/// von wem das Video ist und welche Nummer es hat.
String tiktokKuerzen(String text) => text.replaceAllMapped(tiktokLink, (m) {
      // Ein Punkt oder eine Klammer am Ende gehört zum Satz.
      final ende = RegExp(r'[^A-Za-z0-9_=/-]+$').stringMatch(m[3]!) ?? '';
      return 'https://www.tiktok.com/@${m[1] ?? ''}/video/${m[2]}$ende';
    });

/// Ein Kurzlink wird für jedes Teilen neu erzeugt. TikTok weiß also, von wem
/// er stammt. Darum fragen wir VOR dem Verschicken nach, wohin er führt, und
/// verschicken nur den sauberen Link. Klappt das nicht, bleibt er stehen.
Future<String> tiktokAufloesen(
  String text, {
  Future<Uri?> Function(Uri) umleitung = _umleitung,
}) async {
  var neu = text;
  for (final m in _kurzlink.allMatches(text).take(3)) {
    final pfad = m[0]!.replaceFirst(RegExp('^https?://', caseSensitive: false), '');
    Uri? ziel = Uri.parse('https://${pfad.split('?').first}');
    for (var i = 0; i < 4 && ziel != null; i++) {
      final sauber = tiktokLink.firstMatch('$ziel');
      if (sauber != null) {
        neu = neu.replaceFirst(m[0]!, tiktokKuerzen(sauber[0]!));
        break;
      }
      ziel = await umleitung(ziel);
      final host = ziel?.host ?? '';
      // Nirgendwo anders hin als zu TikTok, und nur mit TLS.
      if (ziel?.scheme != 'https' ||
          !(host == 'tiktok.com' || host.endsWith('.tiktok.com'))) {
        ziel = null;
      }
    }
  }
  return neu;
}

bool hatTiktokKurzlink(String text) => _kurzlink.hasMatch(text);

/// Fragt nur nach der Adresse (HEAD) und lädt keine Seite.
Future<Uri?> _umleitung(Uri von) async {
  final netz = HttpClient();
  try {
    final anfrage = await netz.headUrl(von).timeout(_geduld);
    anfrage.followRedirects = false;
    final antwort = await anfrage.close().timeout(_geduld);
    final ziel = antwort.headers.value(HttpHeaders.locationHeader);
    return ziel == null ? null : von.resolve(ziel);
  } on Exception {
    return null;
  } finally {
    netz.close(force: true);
  }
}

const _geduld = Duration(seconds: 4);
