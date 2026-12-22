// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/mcp/chat_media.dart';
import 'package:fluffychat/mcp/mcp_protocol.dart';
import 'package:fluffychat/mcp/message_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  group('McpToolResult mit Bild und Datei', () {
    test('Text zuerst, dann Bild und eingebettetes PDF als base64', () {
      final png = Uint8List.fromList([1, 2, 3]);
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7'));
      final json = McpToolResult.json(
        {'filename': 'a.png'},
        attachments: [
          McpImageContent(png, 'image/png'),
          McpResourceContent(
            uri: 'file:///Users/x/Downloads/Omnigram/v.pdf',
            mimeType: 'application/pdf',
            bytes: pdf,
          ),
        ],
      ).toJson();
      expect(json['isError'], false);
      expect(json['content'], [
        {'type': 'text', 'text': '{"filename":"a.png"}'},
        {'type': 'image', 'data': 'AQID', 'mimeType': 'image/png'},
        {
          'type': 'resource',
          'resource': {
            'uri': 'file:///Users/x/Downloads/Omnigram/v.pdf',
            'mimeType': 'application/pdf',
            'blob': base64Encode(pdf),
          },
        },
      ]);
    });

    test('Ohne Anhänge bleibt es ein einzelner Text', () {
      expect(const McpToolResult('Hallo').toJson(), {
        'content': [
          {'type': 'text', 'text': 'Hallo'},
        ],
        'isError': false,
      });
    });
  });

  group('chooseImageSource', () {
    const limit = ChatMediaLimits.inlineImageBytes;

    test('Kleine Bilder und unbekannte Größe: das Original', () {
      expect(
        chooseImageSource(size: 1000, hasThumbnail: true),
        ChatImageSource.original,
      );
      expect(
        chooseImageSource(size: limit, hasThumbnail: false),
        ChatImageSource.original,
      );
      expect(
        chooseImageSource(size: null, hasThumbnail: false),
        ChatImageSource.original,
      );
    });

    test('Zu groß: Vorschaubild, sonst gar nichts', () {
      expect(
        chooseImageSource(size: limit + 1, hasThumbnail: true),
        ChatImageSource.thumbnail,
      );
      expect(
        chooseImageSource(size: limit + 1, hasThumbnail: false),
        ChatImageSource.tooLarge,
      );
    });
  });

  test('sniffImageMimeType erkennt die Formate, die Claude lesen kann', () {
    Uint8List bytes(List<int> b) => Uint8List.fromList([...b, 0, 0, 0, 0]);
    expect(sniffImageMimeType(bytes([0xFF, 0xD8, 0xFF, 0xE0])), 'image/jpeg');
    expect(
      sniffImageMimeType(
        bytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      ),
      'image/png',
    );
    expect(sniffImageMimeType(bytes('GIF89a'.codeUnits)), 'image/gif');
    expect(
      sniffImageMimeType(
        bytes([...'RIFF'.codeUnits, 1, 2, 3, 4, ...'WEBP'.codeUnits]),
      ),
      'image/webp',
    );
    // HEIC (ftypheic) und zu kurze Daten: nicht direkt zeigbar.
    expect(
      sniffImageMimeType(bytes([0, 0, 0, 24, ...'ftypheic'.codeUnits])),
      isNull,
    );
    expect(sniffImageMimeType(Uint8List.fromList([0xFF])), isNull);
  });

  test('mediaKind nach Typ, MIME-Typ und Dateiname', () {
    ChatMediaKind kind(String type, String mime, String name) =>
        mediaKind(messageType: type, mimeType: mime, filename: name);
    expect(
      kind(MessageTypes.Image, 'image/heic', 'a.heic'),
      ChatMediaKind.image,
    );
    expect(kind(MessageTypes.Sticker, 'image/webp', 's'), ChatMediaKind.image);
    expect(kind(MessageTypes.File, 'application/pdf', 'x'), ChatMediaKind.pdf);
    expect(kind(MessageTypes.File, '', 'Vertrag.PDF'), ChatMediaKind.pdf);
    expect(
      kind(MessageTypes.File, 'image/jpeg', 'scan.jpg'),
      ChatMediaKind.image,
    );
    expect(
      kind(MessageTypes.File, 'application/zip', 'a.zip'),
      ChatMediaKind.file,
    );
    expect(kind(MessageTypes.Video, 'video/mp4', 'v.mp4'), ChatMediaKind.file);
    expect(kind(MessageTypes.Audio, 'audio/ogg', 'v.ogg'), ChatMediaKind.file);
  });

  group('Dateinamen', () {
    test('uniqueFileName zählt hoch, solange der Name belegt ist', () {
      final taken = {'Vertrag.pdf', 'Vertrag (2).pdf', 'README'};
      expect(uniqueFileName('neu.pdf', taken.contains), 'neu.pdf');
      expect(uniqueFileName('Vertrag.pdf', taken.contains), 'Vertrag (3).pdf');
      expect(uniqueFileName('README', taken.contains), 'README (2)');
    });

    test('safeFileName: kein Pfad, keine Sonderzeichen, Endung ergänzt', () {
      expect(safeFileName('../../etc/passwd'), 'passwd');
      expect(safeFileName(r'C:\Temp\a.pdf'), 'a.pdf');
      expect(safeFileName('.hidden'), 'hidden');
      expect(safeFileName('a:b?.txt'), 'a_b_.txt');
      expect(safeFileName('  '), 'file');
      expect(
        safeFileName('Das ist der Vertrag', mimeType: 'application/pdf'),
        'Das ist der Vertrag.pdf',
      );
      expect(safeFileName('image.jpg', mimeType: 'image/png'), 'image.jpg');
      final long = safeFileName('${'x' * 300}.pdf');
      expect(long.length, 150);
      expect(long, endsWith('.pdf'));
    });

    test('saveMediaFile legt den Ordner an und überschreibt nichts', () async {
      final temp = await Directory.systemTemp.createTemp('chat_media_test');
      addTearDown(() => temp.delete(recursive: true));
      final folder = Directory('${temp.path}/Omnigram');
      final first = await saveMediaFile(
        folder,
        'a.pdf',
        Uint8List.fromList([1]),
      );
      final second = await saveMediaFile(
        folder,
        'a.pdf',
        Uint8List.fromList([2]),
      );
      expect(first.path, endsWith('/Omnigram/a.pdf'));
      expect(second.path, endsWith('/Omnigram/a (2).pdf'));
      expect(await first.readAsBytes(), [1]);
      expect(await second.readAsBytes(), [2]);
    });
  });

  group('Nachrichten mit Anhang', () {
    late Client client;
    late Room room;
    setUpAll(() async {
      // Ohne vodozemac (prepareTestClient braucht die native Bibliothek).
      client = Client(
        'chat_media_test',
        database: await MatrixSdkDatabase.init(
          'chat_media_test',
          database: await databaseFactoryFfi.openDatabase(':memory:'),
          sqfliteFactory: databaseFactoryFfi,
        ),
      );
      room = Room(id: RoomId('!r:x'), client: client)
        // Absender im Speicher, sonst fragt das SDK nach dem Profil.
        ..setState(
          StrippedStateEvent(
            type: EventTypes.RoomMember,
            content: {'membership': 'join', 'displayname': 'Anna'},
            senderId: UserId('@a:x'),
            stateKey: '@a:x',
          ),
        );
    });

    var n = 0;
    Event event(
      Map<String, Object?> content, {
      String type = EventTypes.Message,
    }) => Event(
      type: type,
      content: content,
      eventId: EventId('\$e${n++}'),
      senderId: UserId('@a:x'),
      originServerTs: DateTime(2026, 12, 16, 18, 23),
      room: room,
    );

    Map<String, Object?> json(Event e) =>
        messageJson(client, const MatrixDefaultLocalizations(), e, e);

    test('read_messages: Bild mit Bildunterschrift und Vorschaubild', () {
      final image = event({
        'msgtype': 'm.image',
        'body': 'Das ist der Vertrag',
        'filename': 'image.jpg',
        'file': {'url': 'mxc://x/1'},
        'info': {
          'mimetype': 'image/jpeg',
          'size': 245760,
          'thumbnail_file': {'url': 'mxc://x/2'},
        },
      });
      final message = json(image);
      expect(message['sender'], 'Anna');
      expect(message['text'], '[Bild] image.jpg: Das ist der Vertrag');
      expect(message['media'], {
        'filename': 'image.jpg',
        'mimetype': 'image/jpeg',
        'size': 245760,
        'has_thumbnail': true,
      });
    });

    test('read_messages: Datei ohne Größe, Sticker ohne Vorschau', () {
      expect(
        json(
          event({
            'msgtype': 'm.file',
            'body': 'Vertrag.pdf',
            'url': 'mxc://x/3',
            'info': {'mimetype': 'application/pdf'},
          }),
        )['media'],
        {
          'filename': 'Vertrag.pdf',
          'mimetype': 'application/pdf',
          'has_thumbnail': false,
        },
      );
      expect(
        json(
          event({
            'body': 'Daumen hoch',
            'url': 'mxc://x/4',
            'info': {'mimetype': 'image/png', 'size': 1200},
          }, type: EventTypes.Sticker),
        )['media'],
        {
          'filename': 'Daumen hoch',
          'mimetype': 'image/png',
          'size': 1200,
          'has_thumbnail': false,
        },
      );
    });

    test('read_messages: Text, Standort und Anhang ohne URL: kein media', () {
      expect(
        json(event({'msgtype': 'm.text', 'body': 'Hallo'})),
        isNot(contains('media')),
      );
      expect(
        json(
          event({
            'msgtype': 'm.location',
            'body': 'Hier',
            'geo_uri': 'geo:52.5,13.4',
          }),
        ),
        isNot(contains('media')),
      );
      expect(
        json(event({'msgtype': 'm.image', 'body': 'kaputt.jpg'})),
        isNot(contains('media')),
      );
    });

    group('get_media', () {
      final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);
      final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10]);
      final heic = Uint8List.fromList([0, 0, 0, 24, ...'ftypheic'.codeUnits]);
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 Vertrag'));
      const big = ChatMediaLimits.inlineImageBytes + 1;
      late Directory temp;
      late List<String> loaded;
      setUp(() async {
        temp = await Directory.systemTemp.createTemp('get_media_test');
        loaded = [];
      });
      tearDown(() => temp.delete(recursive: true));

      Future<Directory> folder() async => Directory('${temp.path}/Omnigram');
      Future<Directory> noFolder() async =>
          throw StateError('nothing should be saved');

      /// Liefert [original] und [preview] und merkt sich, was geladen wurde.
      MediaDownload fake(Uint8List original, [Uint8List? preview]) =>
          (event, {required thumbnail}) async {
            loaded.add(thumbnail ? 'thumbnail' : 'original');
            return MatrixFile(
              bytes: thumbnail ? preview ?? original : original,
              name: 'x',
            );
          };

      Event image({
        int? size,
        bool thumbnail = false,
        String mime = 'image/jpeg',
      }) => event({
        'msgtype': 'm.image',
        'body': 'image.jpg',
        'url': 'mxc://x/1',
        'info': {
          'mimetype': mime,
          'size': ?size,
          if (thumbnail) 'thumbnail_url': 'mxc://x/2',
        },
      });

      Map<String, Object?> text(McpToolResult r) =>
          jsonDecode(r.text) as Map<String, Object?>;

      test('Kleines Bild: das Original als Bild, nichts gespeichert', () async {
        final e = image(size: jpeg.length, thumbnail: true);
        final r = await deliverChatMedia(
          e,
          folder: noFolder,
          download: fake(jpeg),
        );
        expect(loaded, ['original']);
        expect(r.attachments.single.toJson(), {
          'type': 'image',
          'data': base64Encode(jpeg),
          'mimeType': 'image/jpeg',
        });
        expect(text(r), {
          'event_id': e.eventId,
          'filename': 'image.jpg',
          'mimetype': 'image/jpeg',
          'size': jpeg.length,
          'shown': 'original',
        });
      });

      test(
        'Großes Bild: nur das Vorschaubild wird geladen und gezeigt',
        () async {
          final r = await deliverChatMedia(
            image(size: big, thumbnail: true),
            folder: noFolder,
            download: fake(jpeg, png),
          );
          expect(loaded, ['thumbnail']);
          expect(
            (r.attachments.single as McpImageContent).mimeType,
            'image/png',
          );
          final info = text(r);
          expect(info['shown'], 'thumbnail');
          expect(info['size'], big);
          expect(info['note'], contains('save: true'));
        },
      );

      test('Zu groß ohne Vorschau, save: Original gespeichert', () async {
        final r = await deliverChatMedia(
          image(thumbnail: false),
          save: true,
          folder: folder,
          // Ohne angegebene Größe zählt die echte nach dem Laden.
          download: fake(Uint8List(big)),
        );
        expect(loaded, ['original']);
        expect(r.attachments, isEmpty);
        final info = text(r);
        expect(info['shown'], 'none');
        expect(info['saved_path'], '${temp.path}/Omnigram/image.jpg');
        expect(File(info['saved_path'] as String).lengthSync(), big);
        expect(info['note'], contains('saved'));
      });

      test('HEIC ohne Vorschau: nicht zeigbar, Hinweis auf save', () async {
        final r = await deliverChatMedia(
          image(size: heic.length, mime: 'image/heic'),
          folder: noFolder,
          download: fake(heic),
        );
        expect(r.attachments, isEmpty);
        expect(text(r)['shown'], 'none');
        expect(text(r)['note'], contains('image/heic'));
      });

      test('PDF: eingebettet und in Downloads gespeichert', () async {
        final r = await deliverChatMedia(
          event({
            'msgtype': 'm.file',
            'body': 'Vertrag.pdf',
            'url': 'mxc://x/3',
            'info': {'mimetype': 'application/pdf'},
          }),
          folder: folder,
          download: fake(pdf),
        );
        final path = '${temp.path}/Omnigram/Vertrag.pdf';
        expect(text(r)['saved_path'], path);
        expect(File(path).readAsBytesSync(), pdf);
        expect(r.attachments.single.toJson(), {
          'type': 'resource',
          'resource': {
            'uri': Uri.file(path).toString(),
            'mimeType': 'application/pdf',
            'blob': base64Encode(pdf),
          },
        });
      });

      test('Video: nur gespeichert, Pfad und Größe', () async {
        final r = await deliverChatMedia(
          event({
            'msgtype': 'm.video',
            'body': 'clip.mp4',
            'url': 'mxc://x/5',
            'info': {'mimetype': 'video/mp4'},
          }),
          folder: folder,
          download: fake(Uint8List(10)),
        );
        expect(r.attachments, isEmpty);
        expect(text(r)['saved_path'], '${temp.path}/Omnigram/clip.mp4');
        expect(text(r)['size'], 10);
      });

      test('Text oder nicht entschlüsselt: Fehler fürs Werkzeug', () {
        expect(
          deliverChatMedia(
            event({'msgtype': 'm.text', 'body': 'Hallo'}),
            download: fake(jpeg),
          ),
          throwsA(isA<McpToolException>()),
        );
        expect(
          deliverChatMedia(
            event({
              'algorithm': 'm.megolm.v1.aes-sha2',
            }, type: EventTypes.Encrypted),
            download: fake(jpeg),
          ),
          throwsA(
            isA<McpToolException>().having(
              (e) => e.message,
              'message',
              contains('decrypted'),
            ),
          ),
        );
      });
    });
  });
}
