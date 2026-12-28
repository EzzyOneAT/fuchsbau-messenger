import 'dart:io' show RawZLibFilter;
import 'dart:typed_data';

/// Entpackt höchstens [hoechstens] Bytes. Ein paar Kilobyte können sich sonst
/// zu Gigabytes aufblasen. Wirft bei allem anderen eine [FormatException].
Uint8List entpacken(Uint8List daten, {required bool roh, required int hoechstens}) {
  final filter = RawZLibFilter.inflateFilter(raw: roh)
    ..process(daten, 0, daten.length);
  final fertig = BytesBuilder(copy: false);
  while (true) {
    final teil = filter.processed(flush: false);
    if (teil == null || teil.isEmpty) return fertig.takeBytes();
    fertig.add(teil);
    if (fertig.length > hoechstens) throw const FormatException('zu groß');
  }
}

final _crcTafel = Uint32List.fromList([
  for (var n = 0; n < 256; n++)
    Iterable<int>.generate(8).fold(
      n,
      (c, _) => c.isOdd ? 0xEDB88320 ^ (c >> 1) : c >> 1,
    ),
]);

/// Die Prüfsumme, die ZIP und PNG benutzen.
int crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final z in bytes) {
    c = _crcTafel[(c ^ z) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}
