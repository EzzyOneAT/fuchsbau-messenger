import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'adresse.dart';
import 'code.dart';
import 'scanner.dart';
import 'sprache.dart';

/// Die Eingabefelder für den Server. Man kann auch eine ganze Einladung in das
/// erste Feld einfügen oder am Handy ihren QR-Code scannen.
class ServerFelder extends StatelessWidget {
  final TextEditingController adresse;
  final TextEditingController code;
  final TextEditingController? einladung; // nur für ein neues Konto
  final VoidCallback onFertig;

  const ServerFelder({
    super.key,
    required this.adresse,
    required this.code,
    this.einladung,
    required this.onFertig,
  });

  /// Prüft die Eingaben. Gibt entweder den Server oder einen Fehler zurück.
  static ({Uri? adresse, String? code, String? fehler}) lesen(
    String adresse,
    String code,
  ) {
    final uri = serverAdresse(adresse);
    final serverCode = serverCodeLesen(code);
    final fehler = uri == null
        ? tr('Bitte gib eine Server-Adresse ein, z. B. 192.168.8.20:8765')
        : serverCode == null
            ? tr('Der Server-Code sieht so aus: SRV-7K2M-9QXD-4TRW-H6PA')
            : null;
    return (adresse: uri, code: serverCode, fehler: fehler);
  }

  Future<void> _scannen(BuildContext context) async {
    final text = await Scanner.scannen(
      tr('Einladung scannen'),
      (text) => serverTextLesen(text) == null ? null : text,
    );
    if (text != null && context.mounted) _uebernehmen(text);
  }

  void _uebernehmen(String text) {
    final server = serverTextLesen(text);
    if (server == null) return;
    adresse.text = '${server.adresse.host}:${server.adresse.port}';
    code.text = server.code;
    einladung?.text = server.einladung;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: adresse,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          onChanged: _uebernehmen,
          decoration: InputDecoration(
            labelText: tr('Server-Adresse'),
            helperText: einladung == null
                ? null
                : tr('Füge hier einfach die ganze Einladung ein.'),
            helperMaxLines: 3,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: code,
          autocorrect: false,
          textCapitalization: TextCapitalization.characters,
          textInputAction:
              einladung == null ? TextInputAction.done : TextInputAction.next,
          onSubmitted: einladung == null ? (_) => onFertig() : null,
          decoration: InputDecoration(
            labelText: tr('Server-Code'),
            hintText: 'SRV-…',
          ),
        ),
        if (einladung != null) ...[
          const SizedBox(height: 12),
          TextField(
            controller: einladung,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            onSubmitted: (_) => onFertig(),
            decoration: InputDecoration(
              labelText: tr('Einladungs-Code'),
              hintText: 'EIN-…',
            ),
          ),
        ],
        if (einladung != null && Platform.isAndroid) ...[
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () => _scannen(context),
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(tr('Einladung scannen')),
          ),
        ],
      ],
    );
  }
}
