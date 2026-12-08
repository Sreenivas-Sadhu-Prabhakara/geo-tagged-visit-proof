import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:visit_proof/domain/jpeg.dart';
import 'package:visit_proof/domain/pdf.dart';

import 'support.dart';

void main() {
  group('JPEG header', () {
    test('reads size and components of a real JPEG', () {
      final info = readJpegInfo(fixture('plain.jpg'))!;
      expect(info.width, 64);
      expect(info.height, 48);
      expect(info.components, 3);
      expect(info.orientation, 1);
      expect(info.displayWidth, 64);
    });

    test('reads EXIF orientation 6 and swaps the displayed size', () {
      final info = readJpegInfo(fixture('rotated6.jpg'))!;
      expect(info.orientation, 6);
      expect(info.isQuarterTurned, isTrue);
      expect(info.displayWidth, 48);
      expect(info.displayHeight, 64);
    });

    test('rejects what is not a JPEG, or is cut short', () {
      expect(readJpegInfo(Uint8List.fromList([1, 2, 3, 4, 5])), isNull);
      expect(readJpegInfo(Uint8List(0)), isNull);
      final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0]);
      expect(readJpegInfo(png), isNull);
      final jpeg = fixture('plain.jpg');
      expect(readJpegInfo(Uint8List.sublistView(jpeg, 0, 30)), isNull);
    });
  });

  group('text encoding', () {
    test('Latin-1 letters survive; rupee and peso signs spelled out', () {
      expect(toWinAnsi('Peñaflor'), latin1.encode('Peñaflor'));
      expect(toWinAnsi('₹500'), latin1.encode('Rs.500'));
      expect(toWinAnsi('₱500'), latin1.encode('PHP500'));
      expect(toWinAnsi('a–b'), [0x61, 0x96, 0x62]);
    });

    test('scripts the base fonts lack become "?" and are detected', () {
      expect(toWinAnsi('राम'), [0x3F, 0x3F, 0x3F]);
      expect(hasUnprintable('राम'), isTrue);
      expect(hasUnprintable('José ₹ – ok'), isFalse);
    });

    test('literal strings escape delimiters and high bytes', () {
      expect(pdfString(r'a(b)c\d'), r'(a\(b\)c\\d)');
      expect(pdfString('ñ'), r'(\361)');
    });
  });

  group('metrics and wrapping', () {
    test('Helvetica widths from the AFM', () {
      // "Hello": H722 e556 l222 l222 o556 = 2278 units.
      expect(textWidth('Hello', 10), closeTo(22.78, 1e-9));
      // Bold: H722 e556 l278 l278 o611 = 2445.
      expect(textWidth('Hello', 10, bold: true), closeTo(24.45, 1e-9));
      expect(textWidth('~', 1000), 584);
    });

    test('wrapped lines fit and keep every word', () {
      const s =
          'Cleaned the indoor coil and filters, checked the gas pressure, '
          'tightened the drain pipe and tested cooling for twenty minutes.';
      final lines = wrapText(s, 10, 120);
      expect(lines.length, greaterThan(2));
      for (final l in lines) {
        expect(textWidth(l, 10), lessThanOrEqualTo(120));
      }
      expect(lines.join(' '), s);
    });

    test('a word longer than a line is cut, and newlines are kept', () {
      final lines = wrapText('A${'x' * 80}\nnext', 10, 100);
      for (final l in lines) {
        expect(textWidth(l, 10), lessThanOrEqualTo(100));
      }
      expect(lines.last, 'next');
      expect(lines.join(), 'A${'x' * 80}next');
    });
  });

  group('PDF writer', () {
    test('an empty page is a well-formed PDF', () {
      final doc = PdfDocument(title: 'T', producer: 'P')..addPage();
      final bytes = doc.save('D:20261208000000Z');
      expectWellFormedPdf(bytes);
      final text = latin1.decode(bytes);
      expect(text, contains('/Count 1'));
      expect(text, contains('/Title (T)'));
    });

    test('JPEG is embedded byte-for-byte with its real size', () {
      final jpeg = fixture('rotated6.jpg');
      final doc = PdfDocument();
      final page = doc.addPage();
      final name = doc.addJpeg(jpeg, readJpegInfo(jpeg)!);
      page.image(name, readJpegInfo(jpeg)!, 10, 10, 48, 64);
      final bytes = doc.save('D:20261208000000Z');
      expectWellFormedPdf(bytes);
      final text = latin1.decode(bytes);
      expect(text, contains('/Width 64 /Height 48'));
      expect(text, contains('/Filter /DCTDecode'));
      // The quarter turn for orientation 6: [0 -h w 0 x y+h].
      expect(text, contains('q 0 -64 48 0 10 74 cm /Im1 Do Q'));
      expect(text.contains(latin1.decode(jpeg)), isTrue);
    });

    test('pages are listed in order and each has its own content', () {
      final doc = PdfDocument();
      for (var i = 0; i < 3; i++) {
        doc.addPage().text(10, 10, 'page $i');
      }
      final text = latin1.decode(doc.save('D:20261208000000Z'));
      expect(text, contains('/Count 3'));
      expect(countOf(text, '/Type /Page /Parent'), 3);
      expect(text, contains('(page 2) Tj'));
      expect(doc.pages[2].number, 3);
    });
  });
}
