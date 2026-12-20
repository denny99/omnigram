import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/provisioning.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

/// Messenger (Anhang-Vorschau): wandelt Office-Dateien über den eigenen
/// Konverter-Dienst (omnigram-converter, Gotenberg/LibreOffice) in ein PDF.
///
/// Der Dienst bekommt nie das Zugangs-Token der App, nur ein OpenID-Token
/// von Synapse, das er dort per `/_matrix/federation/v1/openid/userinfo`
/// prüft. Die Datei geht entschlüsselt an den Dienst; er speichert nichts.
class OfficeConverter {
  final Uri baseUrl;
  final http.Client _http;

  OfficeConverter(this.baseUrl, {http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  /// Liest die Adresse aus den Einstellungen; null, wenn keine eingetragen
  /// oder sie keine http(s)-Adresse ist.
  static OfficeConverter? fromSetting(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !uri.hasAuthority) return null;
    if (uri.scheme != 'https' && uri.scheme != 'http') return null;
    return OfficeConverter(uri);
  }

  static final _cache = <String, Uint8List>{};

  /// `<Adresse>/convert`, auch wenn die Adresse mit `/` endet.
  Uri get convertUrl => baseUrl.replace(
    path: '${baseUrl.path.replaceAll(RegExp(r'/+$'), '')}/convert',
  );

  /// Wandelt [bytes] in ein PDF. [cacheKey] (z. B. die Event-ID) hält das
  /// Ergebnis für diese Sitzung im Speicher.
  Future<Uint8List> toPdf({
    required Client client,
    required Uint8List bytes,
    required String filename,
    String? cacheKey,
  }) async {
    final cached = cacheKey == null ? null : _cache[cacheKey];
    if (cached != null) return cached;

    final userId = client.userID;
    if (userId == null) throw const OfficeConverterException.notLoggedIn();
    final OpenIdCredentials token;
    try {
      token = await client.requestOpenIdToken(UserId(userId), {});
    } catch (e, s) {
      Logs().w('Konverter: kein OpenID-Token', e, s);
      throw const OfficeConverterException.notLoggedIn();
    }

    final request = http.MultipartRequest('POST', convertUrl)
      ..headers['Authorization'] = 'Bearer ${token.accessToken}'
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: _safeFilename(filename),
        ),
      );

    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _http.send(request).timeout(const Duration(seconds: 120)),
      );
    } on TimeoutException {
      throw const OfficeConverterException(OfficeConverterFailure.timeout);
    } catch (e) {
      Logs().w('Konverter nicht erreichbar', e);
      throw const OfficeConverterException(OfficeConverterFailure.unreachable);
    }

    if (response.statusCode != 200) {
      String? error;
      try {
        error = (jsonDecode(response.body) as Map)['error'] as String?;
      } catch (_) {}
      Logs().w('Konverter: ${response.statusCode} $error');
      throw OfficeConverterException.fromStatus(response.statusCode);
    }
    final pdf = response.bodyBytes;
    if (pdf.length < 5 || String.fromCharCodes(pdf.sublist(0, 5)) != '%PDF-') {
      throw const OfficeConverterException(OfficeConverterFailure.failed);
    }
    if (cacheKey != null) {
      if (_cache.length >= 10) _cache.remove(_cache.keys.first);
      _cache[cacheKey] = pdf;
    }
    return pdf;
  }

  /// Nur der Name geht mit, ohne Pfad; LibreOffice braucht die Endung.
  static String _safeFilename(String name) {
    final base = name.split(RegExp(r'[/\\]')).last.trim();
    return base.isEmpty ? 'document' : base;
  }
}

enum OfficeConverterFailure {
  notLoggedIn,
  unauthorized,
  tooLarge,
  unsupported,
  unreachable,
  timeout,
  failed,
}

class OfficeConverterException implements LocalizedError {
  final OfficeConverterFailure failure;

  const OfficeConverterException(this.failure);

  const OfficeConverterException.notLoggedIn()
    : failure = OfficeConverterFailure.notLoggedIn;

  factory OfficeConverterException.fromStatus(int status) =>
      OfficeConverterException(switch (status) {
        401 || 403 => OfficeConverterFailure.unauthorized,
        413 => OfficeConverterFailure.tooLarge,
        415 => OfficeConverterFailure.unsupported,
        502 || 503 || 404 => OfficeConverterFailure.unreachable,
        504 => OfficeConverterFailure.timeout,
        _ => OfficeConverterFailure.failed,
      });

  @override
  String message(L10n l10n) => switch (failure) {
    OfficeConverterFailure.notLoggedIn || OfficeConverterFailure.unauthorized =>
      l10n.filePreviewConverterUnauthorized,
    OfficeConverterFailure.tooLarge => l10n.filePreviewConverterTooLarge,
    OfficeConverterFailure.unsupported => l10n.filePreviewConverterUnsupported,
    OfficeConverterFailure.unreachable => l10n.filePreviewConverterUnreachable,
    OfficeConverterFailure.timeout => l10n.filePreviewConverterTimeout,
    OfficeConverterFailure.failed => l10n.filePreviewConverterFailed,
  };

  @override
  String toString() => 'OfficeConverterException(${failure.name})';
}
