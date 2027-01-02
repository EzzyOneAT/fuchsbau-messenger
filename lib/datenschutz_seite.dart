import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'farben.dart';

/// Was mit den Daten passiert, in einfachen Worten.
///
/// Speichert der Server einmal etwas Neues, muss das auch hier stehen. Ein Test
/// (hilfsfunktionen_test.dart) erinnert daran.
class DatenschutzSeite extends StatelessWidget {
  const DatenschutzSeite({super.key});

  static const kontakt = 'fuchsbau.chat@gmail.com';
  static const stand = '2. Januar 2027';

  static const _abschnitte = [
    (
      'Kurz gesagt',
      'Was du schreibst, schickst und sagst, können nur du und dein Gegenüber '
          'lesen und hören. Es gibt keine Werbung, keine Statistik und keinen '
          'Verkauf von Daten. Die App braucht weder deine Telefonnummer noch '
          'dein Adressbuch.',
    ),
    (
      'Was der Server speichert',
      '• Deinen Code, deinen Namen in der App und deine öffentlichen Schlüssel\n'
          '• Deine Kontakte, offene Anfragen und wen du blockiert hast\n'
          '• In welchen Gruppen du bist, aber nicht, wie sie heißen\n'
          '• Ob du ein zweites Gerät gekoppelt hast und ob deine App das schon '
          'kann\n'
          '• Prüfwerte, mit denen sich deine App und deine Kontosicherung '
          'ausweisen\n'
          '• Einladungen, die du erstellt hast: bis sie eingelöst sind, '
          'höchstens 7 Tage\n'
          'Alles andere bleibt, bis du dein Konto löschst.',
    ),
    (
      'Nachrichten, Bilder, Videos und Dateien',
      'Sie liegen nur verschlüsselt auf dem Server und nur, bis sie abgeholt '
          'sind, höchstens 24 Stunden. Der Server sieht dabei, von wem an wen '
          'etwas geht, wann und ungefähr wie groß es ist. Den Inhalt kann er '
          'nicht lesen. Aus Bildern und Videos entfernt deine App vorher Ort, '
          'Datum und Handymodell. Auch Profilbild und Status kennt er nicht. Er merkt, ob '
          'du gerade online bist, und zeigt es deinen Kontakten, schreibt es '
          'aber nicht auf.',
    ),
    (
      'Anrufe',
      'Der Ton läuft verschlüsselt über den Server und wird nicht gespeichert. '
          'Auch nicht, wer wann mit wem telefoniert hat.',
    ),
    (
      'Deine IP-Adresse',
      'Der Server braucht sie, um dir zu antworten und um Angriffe abzuwehren. '
          'Er hält sie nur im Arbeitsspeicher und schreibt sie nirgends auf. '
          'Andere Nutzer sehen sie nicht. Der Server ist gemietet. Auch der '
          'Vermieter kann technisch sehen, welche Adressen sich verbinden.',
    ),
    (
      'Auf deinem Gerät',
      'Konto, Schlüssel und Chats liegen dort verschlüsselt. Chats löschen sich '
          'spätestens nach 24 Stunden.',
    ),
    (
      'Videos von anderen Diensten',
      'Tippst du bei YouTube, TikTok, Facebook oder Instagram auf „Video '
          'ansehen“, erfährt der Dienst deine IP-Adresse und welches Video du '
          'ansiehst. Verschickst du einen Kurzlink, fragt die App vorher beim '
          'Dienst nach, wohin er führt. Sonst erfahren diese Dienste nichts.',
    ),
    (
      'Links zu anderen Webseiten',
      'Die App öffnet sie nur, wenn du sie antippst und danach noch einmal '
          'zustimmst. Was die Webseite oder dein Browser dann speichert, kann '
          'die App nicht beeinflussen. Mein Server erfährt nicht, was du '
          'öffnest.',
    ),
    (
      'Alles löschen',
      'Einstellungen → Konto löschen. Dann verschwinden dein Konto und alles, '
          'was dazugehört, sofort vom Server. In einer Sicherungskopie des '
          'Servers kann es noch stehen, bis ich sie lösche. Nachrichten sind '
          'darin nie enthalten.',
    ),
    (
      'Deine Rechte',
      'Du darfst fragen, was über dich gespeichert ist, und es berichtigen, '
          'einschränken, mitnehmen oder löschen lassen. Schreib mir dafür eine '
          'E-Mail. Beschweren kannst du dich auch bei der österreichischen '
          'Datenschutzbehörde (dsb.gv.at). Gespeichert wird nur, was der '
          'Messenger braucht, um für dich zu funktionieren (Art. 6 Abs. 1 '
          'lit. b DSGVO).',
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Datenschutz')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              for (final (titel, text) in _abschnitte) ...[
                Semantics(
                  header: true,
                  child: Text(
                    titel,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: Farben.minze,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(text, style: const TextStyle(height: 1.45)),
                const SizedBox(height: 24),
              ],
              const Text(
                'Verantwortlich ist Fabian, der den Messenger privat betreibt. '
                'Schreib in die E-Mail bitte nichts Geheimes, sie ist nicht '
                'Ende-zu-Ende-verschlüsselt.',
                style: TextStyle(height: 1.45),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(const ClipboardData(text: kontakt));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('E-Mail-Adresse kopiert.')),
                  );
                },
                icon: const Icon(Icons.copy),
                label: const Text(kontakt),
              ),
              const SizedBox(height: 12),
              const Text('Stand: $stand', style: TextStyle(color: Farben.leise)),
            ],
          ),
        ),
      );
}
