import 'dart:async';
import 'dart:io';

// Säubert Links, bevor sie das Gerät verlassen. Ohne Flutter, weil auch der
// Testfuchs das benutzt.

String linksKuerzen(String text) => instagramKuerzen(
    facebookKuerzen(tiktokKuerzen(youtubeKuerzen(text))));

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

/// TikTok hängt an geteilte Links Kennungen („?_t=…“). Es bleibt nur übrig,
/// von wem das Video ist und welche Nummer es hat.
String tiktokKuerzen(String text) => text.replaceAllMapped(tiktokLink, (m) {
      return 'https://www.tiktok.com/@${m[1] ?? ''}/video/${m[2]}'
          '${_satzende(m[3]!)}';
    });

/// Ein Punkt oder eine Klammer am Ende gehört zum Satz, nicht zum Link.
String _satzende(String rest) =>
    RegExp(r'[^A-Za-z0-9_=/-]+$').stringMatch(rest) ?? '';

/// Der Link zu einem Facebook-Video: Art, Nummer, Rest.
final facebookLink = RegExp(
  r'(?<![\w.@/-])(?:https?://)?(?:(?:www|m|web|mbasic)\.)?facebook\.com/'
  r'(reels?/|(?:watch/?|video\.php)\?(?:[^\s<>"#]{0,200}&)?v=|'
  r'[\w.%-]{1,80}/videos/(?:[\w.%-]{1,150}/)?)'
  r'(\d{8,20})(?!\d)([^\s<>"]*)',
  caseSensitive: false,
);

/// Ein Reel ist fast immer hochkant, ein anderes Video meistens quer.
bool istReel(Match facebook) =>
    facebook[1]!.toLowerCase().startsWith('reel');

/// Es bleibt nur die Nummer des Videos, ohne „?mibextid=…“ und Ähnliches.
String facebookKuerzen(String text) => text.replaceAllMapped(facebookLink, (m) {
      final art = istReel(m) ? 'reel/' : 'watch/?v=';
      return 'https://www.facebook.com/$art${m[2]}${_satzende(m[3]!)}';
    });

/// Der Link zu einem Beitrag auf Instagram: Art, Nummer, Rest.
final instagramLink = RegExp(
  r'(?<![\w.@/-])(?:https?://)?(?:(?:www|m)\.)?instagram\.com/'
  r'(?:(?!share/)[\w.]{1,40}/)?(reels?|p|tv)/([A-Za-z0-9_-]{8,40})(?![A-Za-z0-9_-])'
  r'([^\s<>"]*)',
  caseSensitive: false,
);

/// Instagram hängt mit „?igsh=…“ an, wer den Link geteilt hat.
String instagramKuerzen(String text) =>
    text.replaceAllMapped(instagramLink, (m) {
      final art = m[1]!.toLowerCase() == 'p' ? 'p' : 'reel';
      return 'https://www.instagram.com/$art/${m[2]}/${_satzende(m[3]!)}';
    });

/// Ein Dienst, dessen Teilen-Knopf Kurzlinks erzeugt.
class _Kurzlink {
  _Kurzlink(this.dienst, this.hosts, String adresse, this.ziel)
      : muster = RegExp(
          '(?<![\\w.@/-])(?:https?://)?(?:$adresse)'
          r'([A-Za-z0-9_-]{5,24})(?![A-Za-z0-9_-])/?(?:\?[^\s<>"]*)?',
          caseSensitive: false,
        );

  final String dienst;
  final List<String> hosts; // Nur dort fragen wir nach.
  final RegExp muster;
  final RegExp ziel;
}

final _kurzlinks = [
  _Kurzlink(
    'TikTok',
    ['tiktok.com'],
    r'(?:vm|vt)\.tiktok\.com/|(?:(?:www|m)\.)?tiktok\.com/t/',
    tiktokLink,
  ),
  _Kurzlink(
    'Facebook',
    ['facebook.com', 'fb.watch'],
    r'fb\.watch/|(?:(?:www|m|web)\.)?facebook\.com/share/[rv]/',
    facebookLink,
  ),
  _Kurzlink(
    'Instagram',
    ['instagram.com'],
    r'(?:www\.)?instagram\.com/share/(?:reels?/|p/)?',
    instagramLink,
  ),
];

/// Ein Kurzlink wird für jedes Teilen neu erzeugt. Der Dienst weiß also, von
/// wem er stammt. Darum fragen wir VOR dem Verschicken nach, wohin er führt,
/// und verschicken nur den sauberen Link. Klappt das nicht, bleibt er stehen.
Future<String> kurzlinksAufloesen(
  String text, {
  Future<Uri?> Function(Uri) umleitung = _umleitung,
}) async {
  var neu = text;
  var fragen = 3; // pro Nachricht
  for (final kurz in _kurzlinks) {
    for (final m in kurz.muster.allMatches(text)) {
      if (fragen-- == 0) return neu;
      final pfad =
          m[0]!.replaceFirst(RegExp('^https?://', caseSensitive: false), '');
      Uri? ziel = Uri.parse('https://${pfad.split('?').first}');
      for (var i = 0; i < 4 && ziel != null; i++) {
        final sauber = kurz.ziel.firstMatch('$ziel');
        if (sauber != null) {
          neu = neu.replaceFirst(m[0]!, linksKuerzen(sauber[0]!));
          break;
        }
        ziel = await umleitung(ziel);
        final host = ziel?.host ?? '';
        // Nirgendwo anders hin als zum selben Dienst, und nur mit TLS.
        if (ziel?.scheme != 'https' ||
            !kurz.hosts.any((h) => host == h || host.endsWith('.$h'))) {
          ziel = null;
        }
      }
    }
  }
  return neu;
}

/// Von welchem Dienst ein Kurzlink im Text ist, oder null.
String? kurzlinkVon(String text) =>
    _kurzlinks.where((k) => k.muster.hasMatch(text)).firstOrNull?.dienst;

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
