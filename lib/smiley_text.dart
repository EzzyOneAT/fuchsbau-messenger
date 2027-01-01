import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'link.dart';
import 'smileys.dart';

/// Das Bild zu einem Smiley.
class SmileyBild extends StatelessWidget {
  final String name;
  final double? groesse;
  const SmileyBild(this.name, {super.key, this.groesse});

  @override
  Widget build(BuildContext context) => Image.asset(
        'assets/smileys/$name.png',
        width: groesse,
        height: groesse,
        filterQuality: FilterQuality.medium,
        semanticLabel: 'Smiley ${name.replaceAll('_', ' ')}',
      );
}

/// Macht aus allem, was [muster] findet, ein Bild.
List<InlineSpan> _spannen(
  String text,
  RegExp muster,
  String Function(Match fund) name,
  double groesse,
) {
  final teile = <InlineSpan>[];
  var ab = 0;
  for (final fund in muster.allMatches(text)) {
    if (fund.start > ab) {
      teile.add(TextSpan(text: text.substring(ab, fund.start)));
    }
    teile.add(WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: SmileyBild(name(fund), groesse: groesse),
    ));
    ab = fund.end;
  }
  if (ab < text.length) teile.add(TextSpan(text: text.substring(ab)));
  return teile;
}

/// Der Text einer Nachricht. Steht darin nur ein Smiley (oder zwei oder drei),
/// ist er groß. [klein] ist er als Zitat: höchstens zwei Zeilen. Mit [onLink]
/// kann man Links antippen.
class SmileyText extends StatefulWidget {
  final String text;
  final bool klein;
  final void Function(Uri link)? onLink;
  const SmileyText(this.text, {super.key, this.klein = false, this.onLink});

  static const _gross = 3;
  static final _emoji = RegExp(
    r'^[\u{1F000}-\u{1FAFF}\u{2300}-\u{23FF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}]',
    unicode: true,
  );

  static bool istGross(String text) {
    final zeichen =
        Smileys.insFeld(text).replaceAll(RegExp(r'\s'), '').characters;
    return zeichen.isNotEmpty &&
        zeichen.length <= _gross &&
        zeichen.every((z) => Smileys.imFeld.hasMatch(z) || _emoji.hasMatch(z));
  }

  @override
  State<SmileyText> createState() => _SmileyTextState();
}

class _SmileyTextState extends State<SmileyText> {
  // Nur neu, wenn sich der Text ändert. Sonst ginge ein Tippen verloren, wenn
  // der Chat gerade in diesem Moment neu gezeichnet wird.
  var _links = <(int, int, TapGestureRecognizer)>[];

  @override
  void initState() {
    super.initState();
    _linksSuchen();
  }

  @override
  void didUpdateWidget(SmileyText alt) {
    super.didUpdateWidget(alt);
    if (alt.text == widget.text) return;
    _wegwerfen();
    _linksSuchen();
  }

  @override
  void dispose() {
    _wegwerfen();
    super.dispose();
  }

  void _wegwerfen() {
    for (final (_, _, tippen) in _links) {
      tippen.dispose();
    }
  }

  void _linksSuchen() => _links = [
        if (widget.onLink != null)
          for (final link in linksFinden(widget.text))
            (
              link.ab,
              link.bis,
              TapGestureRecognizer()..onTap = () => widget.onLink?.call(link.ziel),
            ),
      ];

  List<InlineSpan> _teile(double smiley) {
    final teile = <InlineSpan>[];
    var ab = 0;
    void text(int bis) => teile.addAll(_spannen(
        widget.text.substring(ab, bis), Smileys.muster, (m) => m[1]!, smiley));
    for (final (von, bis, tippen) in _links) {
      text(von);
      teile.add(TextSpan(
        text: widget.text.substring(von, bis),
        style: const TextStyle(
          decoration: TextDecoration.underline,
          decorationColor: Colors.white,
        ),
        recognizer: tippen,
      ));
      ab = bis;
    }
    text(widget.text.length);
    return teile;
  }

  @override
  Widget build(BuildContext context) {
    final klein = widget.klein;
    final (schrift, smiley) = klein
        ? (13.0, 18.0)
        : SmileyText.istGross(widget.text)
            ? (44.0, 68.0)
            : (16.0, 24.0);
    return Text.rich(
      TextSpan(
        style: TextStyle(fontSize: schrift, color: Colors.white),
        children: _teile(smiley),
      ),
      maxLines: klein ? 2 : null,
      overflow: klein ? TextOverflow.ellipsis : null,
    );
  }
}

/// Ein Eingabefeld, in dem man die Smileys gleich als Bild sieht.
class SmileyFeld extends TextEditingController {
  static const maxZeichen = 1000;

  /// So geht der Text auf die Reise.
  String get nachricht => Smileys.ausFeld(text).trim();
  set nachricht(String neu) => text = Smileys.insFeld(neu);

  /// Fügt etwas dort ein, wo der Cursor steht.
  void einfuegen(String neu) {
    if (text.characters.length + neu.characters.length > maxZeichen) return;
    final wo = selection.isValid
        ? selection
        : TextSelection.collapsed(offset: text.length);
    value = TextEditingValue(
      text: text.replaceRange(wo.start, wo.end, neu),
      selection: TextSelection.collapsed(offset: wo.start + neu.length),
    );
  }

  /// Löscht das Markierte oder das Zeichen vor dem Cursor.
  void zurueck() {
    final wo = selection;
    if (!wo.isValid || wo.isCollapsed) {
      final ende = wo.isValid ? wo.end : text.length;
      if (ende == 0) return;
      final letztes = text.substring(0, ende).characters.last;
      selection = TextSelection(
        baseOffset: ende - letztes.length,
        extentOffset: ende,
      );
    }
    einfuegen('');
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (!text.contains(Smileys.imFeld)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return TextSpan(
      style: style,
      children: _spannen(text, Smileys.imFeld, (m) => Smileys.name(m[0]!), 24),
    );
  }
}
