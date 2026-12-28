import 'package:fluffychat/pages/chat/events/email_forward_chain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('emailPlainTextWithLineBreaks', () {
    test('zieht nur Leerraum in Zeilen zusammen, Umbrüche bleiben', () {
      const html =
          '<p>Hi Ihr Zwei, FYI.</p>'
          '<p>Mit freundlichen Grüßen<br>Marco Wertel<br>BAUHAUS AG</p>';
      final text = emailPlainTextWithLineBreaks(html);
      expect(text, contains('Hi Ihr Zwei, FYI.'));
      expect(
        text,
        contains('Mit freundlichen Grüßen\nMarco Wertel\nBAUHAUS AG'),
      );
    });

    test('Head und Style fliegen raus', () {
      const html =
          '<!DOCTYPE html><html><head><style>body{margin:0}</style>'
          '<title>x</title></head><body><p>Hallo</p></body></html>';
      expect(emailPlainTextWithLineBreaks(html), 'Hallo');
    });
  });

  group('parseEmailForwardChain', () {
    test('ohne Weiterleitungsmarke bleibt der ganze Text aktuell', () {
      final chain = parseEmailForwardChain('Hallo Welt');
      expect(chain.stages, isEmpty);
      expect(chain.currentBody, 'Hallo Welt');
    });

    test('Outlook-Kopf wird eine Stufe', () {
      const text =
          'Hi Ihr Zwei, FYI.\n'
          '\n'
          'Von: Marco Wertel <marco.wertel@bauhaus-ag.de>\n'
          'Gesendet: Montag, 28. Dezember 2026 08:10\n'
          'An: Denny Preis\n'
          'Betreff: BHGEE - Aktueller Stand\n'
          '\n'
          'Hallo zusammen, hier der Stand.';
      final chain = parseEmailForwardChain(text);
      expect(chain.currentBody, 'Hi Ihr Zwei, FYI.');
      expect(chain.stages, hasLength(1));
      final s = chain.stages.single;
      expect(s.from, 'Marco Wertel');
      expect(s.address, 'marco.wertel@bauhaus-ag.de');
      expect(s.date, 'Montag, 28. Dezember 2026 08:10');
      expect(s.subject, 'BHGEE - Aktueller Stand');
      expect(s.body, 'Hallo zusammen, hier der Stand.');
    });

    test('mehrere geschachtelte Weiterleitungen werden eine Kette', () {
      const text =
          'Anbei zur Info.\n'
          '\n'
          'Von: A <a@x>\n'
          'Gesendet: 2026-12-27\n'
          'Betreff: WG: Stand\n'
          '\n'
          'Hier wie besprochen.\n'
          '\n'
          'Von: B <b@x>\n'
          'Gesendet: 2026-12-26\n'
          'Betreff: Stand\n'
          '\n'
          'Ursprüngliche Frage.';
      final chain = parseEmailForwardChain(text);
      expect(chain.currentBody, 'Anbei zur Info.');
      expect(chain.stages.map((s) => s.from).toList(), ['A', 'B']);
      expect(chain.stages[0].body, 'Hier wie besprochen.');
      expect(chain.stages[1].body, 'Ursprüngliche Frage.');
    });

    test('„Am … schrieb X <…>:“ wird eine Stufe', () {
      const text =
          'Danke!\n'
          '\n'
          'Am 28.12.2026 um 08:10 schrieb Marco Wertel <marco@x>:\n'
          'Hier der Stand.';
      final chain = parseEmailForwardChain(text);
      expect(chain.stages, hasLength(1));
      expect(chain.stages.single.from, 'Marco Wertel');
      expect(chain.stages.single.address, 'marco@x');
      expect(chain.stages.single.date, '28.12.2026 um 08:10');
      expect(chain.stages.single.body, 'Hier der Stand.');
    });

    test('englische „On … wrote:“-Zeile wird erkannt', () {
      const text =
          'Thanks.\n'
          '\n'
          'On Mon, Dec 28, 2026 at 8:10, Marco <marco@x> wrote:\n'
          'Here it is.';
      final chain = parseEmailForwardChain(text);
      expect(chain.stages, hasLength(1));
      expect(chain.stages.single.from, 'Marco');
      expect(chain.stages.single.address, 'marco@x');
      expect(chain.stages.single.body, 'Here it is.');
    });

    test('Trenner „Weitergeleitete Nachricht“ mit Kopf', () {
      const text =
          'Zur Info.\n'
          '\n'
          '-------- Weitergeleitete Nachricht --------\n'
          'Von: X <x@y>\n'
          'Betreff: Foo\n'
          'An: me\n'
          '\n'
          'Inhalt.';
      final chain = parseEmailForwardChain(text);
      expect(chain.currentBody, 'Zur Info.');
      expect(chain.stages, hasLength(1));
      expect(chain.stages.single.from, 'X');
      expect(chain.stages.single.subject, 'Foo');
      expect(chain.stages.single.body, 'Inhalt.');
    });

    test('nur „Von:“-Zeile ohne weiteres Feld ist keine Stufe (Signatur)', () {
      const text =
          'Hallo,\n'
          '\n'
          'Mit freundlichen Grüßen\n'
          'Marco Wertel\n'
          'Von der Bauhaus-Mannheim';
      final chain = parseEmailForwardChain(text);
      expect(chain.stages, isEmpty);
    });

    test('englische „From/Sent/Subject“-Köpfe werden erkannt', () {
      const text =
          'FYI.\n'
          '\n'
          'From: Marco <marco@x>\n'
          'Sent: Monday\n'
          'Subject: Status\n'
          '\n'
          'Body.';
      final chain = parseEmailForwardChain(text);
      expect(chain.stages, hasLength(1));
      expect(chain.stages.single.from, 'Marco');
      expect(chain.stages.single.subject, 'Status');
    });
  });

  group('EmailForwardedStage.label', () {
    test('Name und Datum zusammen', () {
      const s = EmailForwardedStage(
        from: 'Marco',
        date: '28.12.2026',
        body: '',
      );
      expect(s.label('Früher'), 'Marco · 28.12.2026');
    });

    test('nur Adresse, kein Datum', () {
      const s = EmailForwardedStage(address: 'a@b', body: '');
      expect(s.label('Früher'), 'a@b');
    });

    test('nichts da → Rückfalltext', () {
      const s = EmailForwardedStage(body: '');
      expect(s.label('Früher'), 'Früher');
    });
  });
}
