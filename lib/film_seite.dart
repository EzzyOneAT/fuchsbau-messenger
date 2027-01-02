import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'bausteine.dart';
import 'bild_seite.dart';
import 'dateien.dart';
import 'farben.dart';
import 'filmgeraet.dart';
import 'mp4.dart';
import 'nachricht.dart';
import 'sprache.dart';
import 'verbindung.dart';

/// „1:04“ oder „1:02:03“
String dauerText(Duration dauer) {
  String zwei(int zahl) => '$zahl'.padLeft(2, '0');
  final s = (dauer.inMilliseconds / 1000).round();
  final rest = '${zwei(s ~/ 60 % 60)}:${zwei(s % 60)}';
  if (s >= 3600) return '${s ~/ 3600}:$rest';
  return rest.startsWith('0') ? rest.substring(1) : rest;
}

/// Spielt ein Video aus dem Chat ab. Löscht sich die Nachricht oder ruft jemand
/// an, geht das Fenster zu. Gibt einen Fehlertext zurück, oder null.
Future<String?> videoAnsehen(
  Verbindung verbindung,
  String partner,
  Nachricht n,
) async {
  void pruefen() {
    if (verbindung.nachricht(partner, n.id) == null ||
        verbindung.anrufe.laufend != null) {
      unawaited(Filmgeraet.schliessen());
    }
  }

  SauberesVideo? video;
  try {
    video = await verbindung.videoOeffnen(partner, n);
    verbindung.addListener(pruefen);
    await Filmgeraet.abspielen(
      video,
      // Ab jetzt läuft die Zeit, und der Absender löscht seine Kopie.
      vorher: n.eigene ? null : () => verbindung.bildAngesehen(partner, n.id),
    );
    return null;
  } on FilmFehler catch (fehler) {
    return fehler.text;
  } on DateiFehler {
    return tr('Das Video ist nicht mehr da.');
  } finally {
    verbindung.removeListener(pruefen);
    await video?.schliessen();
  }
}

/// Wie das Video verschickt wird.
enum Qualitaet {
  original('Original', null, 0, 0),
  fullHd('Full HD', 1080, 8000, 3000),
  hd('HD', 720, 4000, 1200);

  const Qualitaet(this.text, this.kante, this.normal, this.mindestens);
  final String text;
  final int? kante; // die kürzere Seite, in Bildpunkten
  final int normal; // Kilobit pro Sekunde
  final int mindestens; // Darunter sieht man nur noch Klötzchen.
}

/// Vor dem Senden: kürzen, verkleinern, ansehen und einen Text dazuschreiben.
/// Gibt true zurück, wenn es verschickt ist.
class FilmSeite extends StatefulWidget {
  final Film film;
  final bool verkleinerbar;

  /// Eben gefilmt, also sonst nirgends gespeichert.
  final bool aufnahme;
  final String empfaenger;

  /// Verschickt das fertige Video. Gibt einen Fehlertext zurück, oder null.
  final Future<String?> Function(
    SauberesVideo video,
    String text,
    void Function(double wert) fortschritt,
  ) senden;

  const FilmSeite({
    super.key,
    required this.film,
    required this.verkleinerbar,
    this.aufnahme = false,
    required this.empfaenger,
    required this.senden,
  });

  /// So groß wird der Ausschnitt ungefähr, in Bytes, und mit welcher Bitrate.
  /// null, wenn er in dieser Qualität nicht unter 200 MB zu bekommen ist.
  static ({int bytes, int bitrate})? schaetzen(
    Film film,
    Qualitaet q,
    Duration von,
    Duration bis,
  ) {
    if (q.kante == null) {
      final bytes = film.groesse(von, bis);
      return bytes > Film.hoechstens ? null : (bytes: bytes, bitrate: 0);
    }
    final sekunden = max(0.1, (bis - von).inMilliseconds / 1000);
    final ton = 25 * 1000 * sekunden;
    // Mehr Bilder pro Sekunde brauchen auch mehr Platz.
    final faktor = film.bilderProSekunde > 40 ? 1.5 : 1.0;
    final passt = (Film.hoechstens * 0.92 - ton) * 8 / sekunden;
    final bitrate = min(q.normal * 1000 * faktor, passt).floor();
    if (bitrate < q.mindestens * 1000 * faktor) return null;
    return (bytes: (bitrate / 8 * sekunden + ton).round(), bitrate: bitrate);
  }

  @override
  State<FilmSeite> createState() => _FilmSeiteState();
}

class _FilmSeiteState extends State<FilmSeite> {
  final _text = TextEditingController();
  late Duration _bis = widget.film.dauer;
  late Duration _von = widget.film.schnitte.first;
  late Qualitaet _qualitaet = Qualitaet.values.firstWhere(
    (q) => _schaetzen(q) != null,
    orElse: () => Qualitaet.original,
  );

  Uint8List? _standbild;
  Duration? _gewuenscht; // dieses Standbild als nächstes
  bool _holt = false;

  String? _arbeit; // Was gerade passiert, oder null.
  double? _wert;
  bool _abgebrochen = false;

  static const _mindestens = Duration(seconds: 1);

  @override
  void initState() {
    super.initState();
    _standbildHolen(_von);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  ({int bytes, int bitrate})? _schaetzen(Qualitaet q) =>
      q != Qualitaet.original && !widget.verkleinerbar
          ? null
          : FilmSeite.schaetzen(widget.film, q, _von, _bis);

  /// Beim Ziehen kommen viele Wünsche. Wichtig ist immer nur der letzte.
  Future<void> _standbildHolen(Duration stelle) async {
    _gewuenscht = stelle;
    if (_holt) return;
    _holt = true;
    while (_gewuenscht != null && mounted) {
      final jetzt = _gewuenscht!;
      _gewuenscht = null;
      final bild = await Filmgeraet.standbild(jetzt);
      if (mounted && bild != null) setState(() => _standbild = bild);
    }
    _holt = false;
  }

  void _ziehen(RangeValues neu) {
    Duration ms(double wert) => Duration(milliseconds: wert.round());
    final schnitte = widget.film.schnitte;
    // Der Anfang springt zur nächsten Stelle, an der ein Video beginnen kann.
    final wunsch = ms(neu.start);
    var von = schnitte.first;
    for (final s in schnitte) {
      if ((s - wunsch).abs() < (von - wunsch).abs()) von = s;
    }
    var bis = ms(neu.end);
    if (bis - von < _mindestens) {
      if (bis != _bis) {
        bis = von + _mindestens;
      } else {
        von = schnitte.lastWhere(
          (s) => s <= bis - _mindestens,
          orElse: () => schnitte.first,
        );
      }
    }
    if (bis > widget.film.dauer) bis = widget.film.dauer;
    if (von != _von) {
      unawaited(_standbildHolen(von));
    } else if (bis != _bis) {
      unawaited(_standbildHolen(bis));
    }
    setState(() {
      _von = von;
      _bis = bis;
      if (_schaetzen(_qualitaet) == null) {
        _qualitaet = Qualitaet.values.firstWhere(
          (q) => _schaetzen(q) != null,
          orElse: () => _qualitaet,
        );
      }
    });
  }

  /// null, wenn man es ganz bis zum Ende will.
  Duration? get _schluss => _bis >= widget.film.dauer ? null : _bis;

  Future<void> _vorschau() => _arbeiten(tr('Vorschau'), () async {
        final video = await widget.film.saeubern(von: _von, bis: _schluss);
        await Filmgeraet.abspielen(video);
      });

  Future<void> _senden() => _arbeiten(tr('Wird vorbereitet'), () async {
        final film = await _verkleinert();
        if (film == null) return;
        final ganz = identical(film, widget.film);
        final video = await film.saeubern(
          von: ganz ? _von : null,
          bis: ganz ? _schluss : null,
        );
        if (_abgebrochen || !mounted) return;
        _zeigen(tr('Wird verschlüsselt'), 0);
        final fehler = await widget.senden(
          video,
          _text.text.trim(),
          (wert) => _zeigen(tr('Wird verschlüsselt'), wert),
        );
        if (fehler != null) throw FilmFehler(fehler);
        if (mounted) Navigator.pop(context, true);
      });

  /// Das Original, wenn nichts zu tun ist. null, wenn abgebrochen wurde.
  Future<Film?> _verkleinert() async {
    final film = widget.film;
    final kante = _qualitaet.kante;
    if (kante == null) return film;
    final plan = _schaetzen(_qualitaet);
    if (plan == null) throw const FilmFehler('Das Video ist zu lang.');
    _zeigen(tr('Wird verkleinert'), 0);
    final faktor = min(1.0, kante / min(film.breite, film.hoehe));
    // Die Technik verlangt gerade Zahlen.
    int gerade(int zahl) => (zahl * faktor / 2).round() * 2;
    final quer = film.drehung % 180 == 0;
    final quelle = await Filmgeraet.verkleinern(
      breite: gerade(quer ? film.breite : film.hoehe),
      hoehe: gerade(quer ? film.hoehe : film.breite),
      bitrate: plan.bitrate,
      von: _von,
      bis: _bis,
      fortschritt: (wert) => _zeigen(tr('Wird verkleinert'), wert),
    );
    if (quelle == null) return null;
    return film.mitBildern(await Film.lesen(quelle), _von, _bis);
  }

  void _zeigen(String was, double wert) {
    if (!mounted) return;
    setState(() {
      _arbeit = was;
      _wert = wert;
    });
  }

  Future<void> _arbeiten(String was, Future<void> Function() aufgabe) async {
    if (_arbeit != null) return;
    _abgebrochen = false;
    FocusScope.of(context).unfocus();
    setState(() {
      _arbeit = was;
      _wert = null;
    });
    String? problem;
    try {
      await aufgabe();
    } on FilmFehler catch (fehler) {
      problem = fehler.text;
    } on DateiFehler {
      problem = tr('Das Video konnte nicht gespeichert werden.');
    } finally {
      if (mounted) setState(() => _arbeit = null);
    }
    if (!mounted) return;
    if (problem != null && !_abgebrochen) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  void _abbrechen() {
    _abgebrochen = true;
    unawaited(Filmgeraet.abbrechen());
  }

  Future<void> _verwerfen() async {
    final ja = await nachfragen(
      context,
      tr('Aufnahme löschen?'),
      tr('Sie ist nirgends gespeichert, auch nicht in deiner Galerie.'),
      tr('Löschen'),
    );
    if (ja && mounted) Navigator.pop(context);
  }

  /// Beim Verschlüsseln gibt es kein Zurück mehr, das dauert nur kurz.
  bool get _aufhaltbar => _arbeit == tr('Wird verkleinert');

  @override
  Widget build(BuildContext context) {
    final film = widget.film;
    final plan = _schaetzen(_qualitaet);
    return PopScope(
      canPop: _arbeit == null && !widget.aufnahme,
      onPopInvokedWithResult: (weg, _) {
        if (weg) return;
        if (_aufhaltbar) _abbrechen();
        if (_arbeit == null) unawaited(_verwerfen());
      },
      child: Scaffold(
        appBar: AppBar(title: Text(tr('Video an {1}', [widget.empfaenger]))),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    _bild(),
                    const SizedBox(height: 8),
                    _kuerzen(film),
                    const SizedBox(height: 8),
                    _groessen(film),
                    const SizedBox(height: 12),
                    Text(
                      _hinweis(plan),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12, color: Farben.leise),
                    ),
                  ],
                ),
              ),
              _arbeit == null || _arbeit == tr('Vorschau')
                  ? _sendenZeile(plan != null && _arbeit == null)
                  : _fortschritt(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bild() => SizedBox(
        height: 220,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black26),
            if (_standbild case final bild?)
              Image.memory(
                bild,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                semanticLabel: tr('Standbild'),
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            Center(
              child: IconButton.filled(
                onPressed: _arbeit == null ? _vorschau : null,
                iconSize: 36,
                icon: const Icon(Icons.play_arrow),
                tooltip: tr('Ausschnitt ansehen'),
              ),
            ),
          ],
        ),
      );

  Widget _kuerzen(Film film) {
    final ende = film.dauer.inMilliseconds.toDouble();
    final von = min(_von.inMilliseconds.toDouble(), ende);
    final bis = _bis.inMilliseconds.toDouble().clamp(von, ende);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RangeSlider(
          max: max(1, ende),
          values: RangeValues(von, bis),
          labels: RangeLabels(dauerText(_von), dauerText(_bis)),
          onChanged: _arbeit == null && film.dauer > _mindestens ? _ziehen : null,
          semanticFormatterCallback: (wert) =>
              dauerText(Duration(milliseconds: wert.round())),
        ),
        // Bei großer Schrift brauchen sie mehrere Zeilen.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 16,
          children: [
            Text(tr('Von {1}', [dauerText(_von)])),
            Text(
              tr('Länge {1}', [dauerText(_bis - _von)]),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            Text(tr('Bis {1}', [dauerText(_bis)])),
          ],
        ),
      ],
    );
  }

  Widget _groessen(Film film) => RadioGroup<Qualitaet>(
        groupValue: _qualitaet,
        onChanged: (q) {
          if (q != null && _arbeit == null) setState(() => _qualitaet = q);
        },
        child: Column(
          children: [
            for (final q in Qualitaet.values)
              if (q.kante == null || min(film.breite, film.hoehe) >= q.kante!)
                _groesse(film, q),
          ],
        ),
      );

  Widget _groesse(Film film, Qualitaet q) {
    final plan = _schaetzen(q);
    final groesser = plan != null && plan.bytes > film.groesse(_von, _bis);
    return RadioListTile<Qualitaet>(
      value: q,
      dense: true,
      enabled: plan != null && _arbeit == null,
      title: Text(
        plan == null
            ? q.text
            : q.kante == null
                ? '${q.text}, ${groesseText(plan.bytes)}'
                : tr('{1}, etwa {2}', [q.text, groesseText(plan.bytes)]),
      ),
      subtitle: Text(
        switch ((q.kante, plan)) {
          (null, null) => tr('Größer als 200 MB. Kürze oder verkleinere es.'),
          (null, _) when film.h265 => tr(
            'Unverändert. Manche PCs können dieses '
            'Format (H.265) nicht abspielen.',
          ),
          (null, _) => tr('Unverändert, in voller Qualität'),
          (_, null) => widget.verkleinerbar
              ? tr('Dafür ist der Ausschnitt zu lang.')
              : tr('Geht am Handy erst ab Android 11.'),
          _ when groesser => tr(
            'Wird größer als das Original, läuft aber auf '
            'jedem Gerät.',
          ),
          _ => tr('Neu komprimiert. Läuft auf jedem Gerät.'),
        },
      ),
    );
  }

  String _hinweis(Object? plan) => [
        if (plan == null) tr('Höchstens 200 MB: Zieh die Punkte näher zusammen.'),
        if (_von > widget.film.schnitte.first)
          tr(
            'Der Anfang geht nur an festen Stellen, sonst müssten die Bilder '
            'davor versteckt mitkommen.',
          ),
        if (widget.film.tonFehlt) tr('Der Ton hat ein fremdes Format und fehlt.'),
        tr(
          'Ort, Datum und andere versteckte Daten werden entfernt. '
          'Nach dem Ansehen löscht sich das Video.',
        ),
      ].join(' ');

  Widget _sendenZeile(bool erlaubt) => Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _text,
                minLines: 1,
                maxLines: 3,
                maxLength: 1000,
                textCapitalization: TextCapitalization.sentences,
                enableIMEPersonalizedLearning: false,
                decoration: InputDecoration(
                  hintText: tr('Text dazu (muss nicht sein)'),
                  counterText: '',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: erlaubt ? _senden : null,
              icon: const Icon(Icons.send),
              tooltip: tr('Video senden'),
            ),
          ],
        ),
      );

  Widget _fortschritt() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${_arbeit!} …'),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: _wert, semanticsLabel: _arbeit),
                ],
              ),
            ),
            if (_aufhaltbar)
              TextButton(onPressed: _abbrechen, child: Text(tr('Abbrechen'))),
          ],
        ),
      );
}
