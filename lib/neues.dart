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

/// Alles, was nach [gesehen] kam. Wer das noch nie gesehen hat, bekommt nur die
/// neueste Version gezeigt.
List<Neues> neuSeit(List<Neues> alle, String? gesehen) => gesehen == null
    ? alle.take(1).toList()
    : alle.takeWhile((n) => n.version != gesehen).toList();
