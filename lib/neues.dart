/// Was sich in einer Version geändert hat.
typedef Neues = ({String version, String text});

/// Liest den Inhalt von assets/neues.txt. Die neueste Version steht oben, und
/// jede beginnt mit einer Zeile wie „# 0.10.6“.
List<Neues> neuesLesen(String datei) => [
      for (final teil in '\n$datei'.replaceAll('\r', '').split('\n# ').skip(1))
        (
          version: teil.split('\n').first.trim(),
          text: teil
              .split('\n')
              .skip(1)
              .join('\n')
              .trim()
              .replaceAll(RegExp('^- ', multiLine: true), '• '),
        ),
    ];

/// Kommt [neu] nach [alt]? Beide sehen so aus: 0.11.0
bool istNeuer(String neu, String alt) {
  if (!RegExp(r'^\d{1,3}(\.\d{1,3}){2}$').hasMatch(neu)) return false;
  int wert(String version) =>
      version.split('.').map(int.parse).fold(0, (w, teil) => w * 1000 + teil);
  return wert(neu) > wert(alt);
}

/// Alles, was nach [gesehen] kam. Wer das noch nie gesehen hat, bekommt nur die
/// neueste Version gezeigt.
List<Neues> neuSeit(List<Neues> alle, String? gesehen) => gesehen == null
    ? alle.take(1).toList()
    : alle.takeWhile((n) => n.version != gesehen).toList();
