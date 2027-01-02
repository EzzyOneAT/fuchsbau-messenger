// Baut eine neue Version für Android und Windows, unterschreibt sie und legt
// sie in server\updates bereit. Gestartet wird das mit neue_version.bat.
//
// Beim ersten Mal entstehen dabei zwei geheime Schlüssel, und zwar AUSSERHALB
// des Projekts, damit sie nie bei GitHub oder am Server landen:
//   app.p12     Android nimmt ein Update nur mit genau diesem Schlüssel an.
//   update.txt  Damit unterschreibt dieses Programm die Update-Angaben.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fuchsbau_messenger/krypto/tresor.dart';
import 'package:fuchsbau_messenger/neues.dart';
import 'package:fuchsbau_messenger/update.dart';
import 'package:fuchsbau_messenger/update_schluessel.dart';
import 'package:fuchsbau_messenger/version.dart';
import 'package:libsignal/libsignal.dart';

final schluesselOrdner = Directory('../fuchsbau_schluessel');
final updates = Directory('server/updates');
const _kopf = '// Schreibt neue_version.bat. Bitte nicht von Hand ändern.\n';

Never abbrechen(String grund) {
  stdout.writeln('\n  !! $grund');
  exit(1);
}

Future<void> main(List<String> was) async {
  if (was.firstOrNull == _mitSchluessel) {
    await unterschreiben(was.skip(1).toList());
    exit(0); // return reicht nicht: libsignal hält das Programm offen.
  }
  schluesselOrdner.createSync();
  await appSchluesselAnlegen();
  await _extra([]);

  final nummer = versionsNummer + 1;
  final (version: name, text: neues) =
      neuesLesen(File('assets/neues.txt').readAsStringSync()).first;
  if (!istNeuer(name, versionsName) || neues.isEmpty) {
    abbrechen('Schreib zuerst ganz oben in assets\\neues.txt, was sich geändert '
        'hat.\n     In die erste Zeile gehört die neue Version, höher als '
        '$versionsName. Beispiel:  # 1.0.0');
  }
  final englisch =
      neuesLesen(File('assets/neues_englisch.txt').readAsStringSync()).first;
  if (englisch.version != name || englisch.text.isEmpty) {
    abbrechen('In assets\\neues_englisch.txt fehlt ganz oben noch $name.');
  }
  stdout.writeln('\nNeue Version: $name\n\n$neues');

  // Erst wenn alles geklappt hat, gilt die neue Nummer.
  final alt = {
    for (final pfad in ['pubspec.yaml', 'lib/version.dart'])
      pfad: File(pfad).readAsStringSync(),
  };
  versionSchreiben(alt['pubspec.yaml']!, nummer, name);
  try {
    await bauen(['apk', '--release', '--target-platform', 'android-arm64,android-x64']);
    await bauen(['windows', '--release']);
    await bereitlegen(nummer, name, neues, englisch.text);
  } on IOException catch (fehler) {
    alt.forEach((pfad, text) => File(pfad).writeAsStringSync(text));
    abbrechen('$fehler');
  }
  stdout.writeln('\nFertig! Version $name liegt in server\\updates.');
  stdout.writeln('  Jede verbundene App bietet sie beim nächsten Verbinden an.');
  stdout.writeln('  Neue Freunde bekommen von dir einmal direkt:');
  stdout.writeln('    Android:  server\\updates\\android-$nummer.apk');
  stdout.writeln('    Windows:  server\\updates\\windows-$nummer.zip');
  exit(0);
}

/// Solange libsignal geladen ist, kann Flutter die Windows-App nicht bauen: Die
/// Datei ist dann in Benutzung. Darum startet sich dieses Programm für alles
/// mit dem Update-Schlüssel kurz ein zweites Mal.
const _mitSchluessel = '--mit-schluessel';
Future<void> _extra(List<String> argumente) => ausfuehren(
      Platform.resolvedExecutable,
      [Platform.script.toFilePath(), _mitSchluessel, ...argumente],
      ueberCmd: false,
    );

/// Ohne Argumente wird nur geprüft, ob der Schlüssel da ist und passt.
Future<void> unterschreiben(List<String> was) async {
  await LibSignal.init();
  final geheim = updateSchluesselLaden();
  if (was.isEmpty) return;
  final [nummer, name, neues, englisch] = was;
  Future<UpdateDatei> angaben(String datei) async {
    final f = File('${updates.path}/$datei');
    final summe = await sha256.bind(f.openRead()).first;
    return UpdateDatei(f.lengthSync(), base64Encode(summe.bytes));
  }

  final fertig = UpdateAngaben(int.parse(nummer), name, neues, {
    'android': await angaben('android-$nummer.apk'),
    'windows': await angaben('windows-$nummer.zip'),
  }, neuesEnglisch: englisch).unterschreiben(geheim);
  File('${updates.path}/angaben.json').writeAsStringSync(jsonEncode(fertig));
}

/// Mit neuen Schlüsseln nähmen die Apps deiner Freunde kein Update mehr an.
void nurBeimErstenMal() {
  if (updateSchluessel.isEmpty) return;
  abbrechen('Im Ordner ${schluesselOrdner.absolute.path} fehlt ein Schlüssel. '
      'Hol den Ordner aus deiner Sicherung!');
}

/// Lädt den Update-Schlüssel oder erzeugt ihn beim allerersten Mal.
IdentityKeyPair updateSchluesselLaden() {
  final datei = File('${schluesselOrdner.path}/update.txt');
  if (!datei.existsSync()) {
    nurBeimErstenMal();
    final neu = IdentityKeyPair.generate();
    datei.writeAsStringSync(base64Encode(neu.serialize()));
    final stelle = File('lib/update_schluessel.dart');
    stelle.writeAsStringSync(stelle.readAsStringSync().replaceFirst(
          "updateSchluessel = ''",
          "updateSchluessel =\n    '${base64Encode(neu.publicKey)}'",
        ));
    stdout.writeln('  Update-Schlüssel erzeugt.');
    return neu;
  }
  final paar =
      IdentityKeyPair.deserialize(bytes: base64Decode(datei.readAsStringSync()));
  if (base64Encode(paar.publicKey) != updateSchluessel) {
    abbrechen('update.txt passt nicht zu lib/update_schluessel.dart.');
  }
  return paar;
}

/// Erzeugt beim allerersten Mal den Schlüssel, mit dem Android die App erkennt.
Future<void> appSchluesselAnlegen() async {
  final datei = File('${schluesselOrdner.path}/app.p12');
  if (datei.existsSync()) return;
  nurBeimErstenMal();
  final passwort = base64UrlEncode(Tresor.zufall(24));
  File('${schluesselOrdner.path}/key.properties')
      .writeAsStringSync('passwort=$passwort\n');
  final java = Platform.environment['JAVA_HOME'];
  final keytool = [
    r'C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe',
    if (java != null) '$java\\bin\\keytool.exe',
  ].firstWhere((p) => File(p).existsSync(),
      orElse: () => abbrechen('keytool.exe von Android Studio fehlt.'));
  final ergebnis = await Process.run(
    keytool,
    [
      ...['-genkeypair', '-keystore', datei.path, '-storetype', 'PKCS12'],
      ...['-alias', 'fuchsbau', '-keyalg', 'RSA', '-keysize', '4096'],
      ...['-validity', '20000', '-dname', 'CN=Fuchsbau Messenger'],
      ...['-storepass:env', 'FUCHSBAU_PASSWORT'],
    ],
    environment: {'FUCHSBAU_PASSWORT': passwort}, // nicht in der Befehlszeile
  );
  if (ergebnis.exitCode != 0) abbrechen('keytool: ${ergebnis.stdout}');
  stdout.writeln('  App-Schlüssel erzeugt.');
  stdout.writeln('  WICHTIG: Kopiere ${schluesselOrdner.absolute.path} auf einen USB-Stick!');
}

void versionSchreiben(String pubspec, int nummer, String name) {
  File('pubspec.yaml').writeAsStringSync(pubspec.replaceFirst(
    RegExp(r'^version: .*$', multiLine: true),
    'version: $name+$nummer',
  ));
  File('lib/version.dart').writeAsStringSync(
    "${_kopf}const versionsNummer = $nummer;\nconst versionsName = '$name';\n",
  );
}

Future<void> bauen(List<String> was) async {
  stdout.writeln('\nBaue ${was.first} … (dauert ein paar Minuten)');
  await ausfuehren('flutter', ['build', ...was]);
}

Future<void> ausfuehren(
  String programm,
  List<String> argumente, {
  bool ueberCmd = true,
}) async {
  final prozess = await Process.start(
    programm,
    argumente,
    runInShell: ueberCmd,
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await prozess.exitCode;
  if (code != 0) {
    throw ProcessException(programm, argumente, 'Das hat nicht geklappt', code);
  }
}

Future<void> bereitlegen(
  int nummer,
  String name,
  String neues,
  String englisch,
) async {
  // Im ZIP steckt ein Ordner. So landet beim Entpacken nichts lose im
  // Download-Ordner.
  final ablage = Directory('build/veroeffentlichen');
  if (ablage.existsSync()) ablage.deleteSync(recursive: true);
  const programm = 'Fuchsbau Messenger';
  final quelle = Directory('build/windows/x64/runner/Release');
  for (final f in quelle.listSync(recursive: true).whereType<File>()) {
    // Rest vom Testen mit Android Studio, 100 MB groß und hier ohne Nutzen.
    if (f.path.endsWith('kernel_blob.bin')) continue;
    final ziel = '${ablage.path}/$programm/${f.path.substring(quelle.path.length + 1)}';
    File(ziel).parent.createSync(recursive: true);
    f.copySync(ziel);
  }
  updates.createSync();
  final apk = File('${updates.path}/android-$nummer.apk');
  final zip = File('${updates.path}/windows-$nummer.zip');
  File('build/app/outputs/flutter-apk/app-release.apk').copySync(apk.path);
  await ausfuehren(
    '${Platform.environment['SystemRoot']}\\System32\\tar.exe',
    ['-a', '-cf', zip.absolute.path, '-C', ablage.path, programm],
    ueberCmd: false,
  );

  // Die Angaben zuletzt: Vorher bietet der Server die neue Version nicht an.
  await _extra(['$nummer', name, neues, englisch]);
  for (final f in updates.listSync().whereType<File>()) {
    final behalten = [apk, zip].any((n) => n.uri.pathSegments.last == f.uri.pathSegments.last);
    if (!behalten && !f.path.endsWith('angaben.json')) f.deleteSync();
  }
}
