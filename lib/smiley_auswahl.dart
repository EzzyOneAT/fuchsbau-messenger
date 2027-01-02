import 'package:material_ui/material_ui.dart';

import 'farben.dart';
import 'smiley_text.dart';
import 'smileys.dart';
import 'sprache.dart';

/// Die Auswahl unter dem Eingabefeld: zuerst die eigenen Smileys, dann die
/// gewöhnlichen. Die zeichnet das Gerät selbst, darum sehen sie überall ein
/// wenig anders aus.
class SmileyAuswahl extends StatelessWidget {
  final SmileyFeld feld;
  final Widget sticker; // die eigenen, im zweiten Reiter
  const SmileyAuswahl({super.key, required this.feld, required this.sticker});

  // Nur welche, die auch ältere Handys kennen.
  static const _gewoehnliche = [
    '😀😁😂🤣😃😄😅😆😉😊😋😎😍😘😗😙😚🙂🤗🤔😐😑😶🙄😏😣😥😮🤐😯😪😫😴😌😛😜😝🤤😒😓😔😕🙃🤑😲'
        '🙁😖😞😟😤😢😭😦😧😨😩😬😰😱😳😵😡😠😷🤒🤕🤢🤧😇🤠🤡🤥🤓😈👿💀👻👽🤖💩😺😸😹😻😼😽🙀😿😾',
    '👍👎👌👊✊🤛🤜👏🙌👐🙏🤝💪👋🤚✋🖖🤘🤙👈👉👆👇🖕🤞👀👅👄💋🙈🙉🙊🤦🤷🙋🙅🙆💃🕺🏃🚶👶👦👧👨👩👴👵'
        '👮🎅👸🤴👼👫👪❤💛💚💙💜🖤💔💕💞💓💗💖💘💝💯💢💥💫💦💨💤',
    '🐶🐱🐭🐹🐰🦊🐻🐼🐨🐯🦁🐮🐷🐸🐵🐔🐧🐦🐤🦆🦅🦉🦇🐺🐗🐴🦄🐝🐛🦋🐌🐞🐜🕷🦂🐢🐍🦎🐙🦑🦐🦀🐡🐠🐟🐬🐳🐋🦈'
        '🐊🐅🐆🦍🐘🦏🐪🐎🐖🐏🐑🐐🦌🐕🐈🐓🦃🐇🐁🌵🎄🌲🌳🌴🌱🍀🍁🍄🌹🌻🌞🌙⭐⚡🔥🌈☔❄⛄🌊',
    '🍏🍎🍐🍊🍋🍌🍉🍇🍓🍒🍑🍍🥝🍅🍆🥑🥒🌶🌽🥕🥔🥐🍞🥖🧀🥚🍳🥓🥞🍗🍖🌭🍔🍟🍕🥙🌮🌯🥗🍝🍜🍲🍣🍱🍤🍙🍚🍦🍰🎂'
        '🍭🍬🍫🍿🍩🍪🥛☕🍵🍶🍺🍻🥂🍷🥃🍸🍹🍾',
    '⚽🏀🏈⚾🎾🏐🏉🎱🏓🏸🥊🎣🎿🏂🏆🥇🥈🥉🎮🎲🎯🎳🎸🎹🥁🎤🎧🎬🎨🚗🚕🚌🚑🚒🚜🚲🛴🚂✈🚀🚁⛵🏠🏰⛺🎡📱💻💾📷💡🔦💰💎🔧🔨'
        '🔩⚙🔫💣🔪🛡🚬⚰🔮💊💉🔑🔒🎁🎈🎉✉📌📎✂✏🔔✅❌❓❗⏰⌛♻⚠🚫🏁',
  ];

  /// Die ältesten Zeichen gibt es auch in Schwarz-Weiß. U+FE0F heißt: bitte
  /// bunt.
  static Iterable<String> _bunt(String gruppe) => gruppe.characters
      .map((z) => z.length == 1 || '🌶🕷🛡'.contains(z) ? '$z\uFE0F' : z);

  @override
  Widget build(BuildContext context) {
    final hoehe = (MediaQuery.sizeOf(context).height * 0.38).clamp(180.0, 320.0);
    return DefaultTabController(
      length: 2 + _gewoehnliche.length,
      child: Container(
        height: hoehe,
        color: Farben.leiste,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TabBar(
                    labelPadding: EdgeInsets.zero,
                    dividerColor: Colors.transparent,
                    tabs: [
                      const Tab(height: 44, child: SmileyBild('fuchs', groesse: 28)),
                      Tab(
                        height: 44,
                        child: Icon(
                          Icons.sticky_note_2_outlined,
                          semanticLabel: tr('Eigene Sticker'),
                        ),
                      ),
                      for (final gruppe in _gewoehnliche)
                        Tab(height: 44, child: _emoji(_bunt(gruppe).first, 22)),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: feld.zurueck,
                  icon: const Icon(Icons.backspace_outlined),
                  tooltip: tr('Löschen'),
                ),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _gitter(60, [
                    for (final name in Smileys.alle)
                      (Smileys.zeichen(name), SmileyBild(name, groesse: 46)),
                  ]),
                  sticker,
                  for (final gruppe in _gewoehnliche)
                    _gitter(48, [
                      for (final z in _bunt(gruppe)) (z, _emoji(z, 28)),
                    ]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emoji(String zeichen, double groesse) => Text(
        zeichen,
        textScaler: TextScaler.noScaling,
        style: TextStyle(fontSize: groesse, color: Colors.white),
      );

  Widget _gitter(double breite, List<(String, Widget)> smileys) =>
      GridView.builder(
        padding: const EdgeInsets.all(8),
        gridDelegate:
            SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: breite),
        itemCount: smileys.length,
        itemBuilder: (_, i) {
          final (zeichen, bild) = smileys[i];
          return InkWell(
            // Der Cursor soll im Textfeld bleiben.
            canRequestFocus: false,
            borderRadius: BorderRadius.circular(10),
            onTap: () => feld.einfuegen(zeichen),
            child: Center(child: bild),
          );
        },
      );
}
