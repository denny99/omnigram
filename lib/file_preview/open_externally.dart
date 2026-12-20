import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/copy_media.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// Messenger (Anhang-Vorschau): öffnet die Datei am Desktop in der App, die
/// das System dafür vorsieht. Dafür muss sie auf die Platte: in einen
/// eigenen Ordner im Temp-Verzeichnis, den der nächste Aufruf leert. So liegt
/// höchstens eine entschlüsselte Datei herum.
Future<bool> openFileExternally(Uint8List bytes, String filename) async {
  try {
    final dir = Directory(
      p.join((await getTemporaryDirectory()).path, 'messenger-open'),
    );
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    final target = File(p.join(dir.path, safeFileName(filename)));
    await target.writeAsBytes(bytes, flush: true);
    return await launchUrl(Uri.file(target.path));
  } catch (e, s) {
    Logs().w('Datei nicht extern geöffnet', e, s);
    return false;
  }
}
