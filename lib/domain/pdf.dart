import 'dart:convert';
import 'dart:typed_data';

import 'jpeg.dart';

/// A deliberately small PDF 1.4 writer: A4 pages, the two built-in Helvetica
/// fonts, straight lines, filled rectangles, and JPEGs embedded byte-for-byte
/// (DCTDecode, no re-encoding, so the SHA-256 on the report is of the very
/// bytes in it). No compression: text streams are a few KB, photos dominate.
///
/// Written against ISO 32000-1; checked by the tests for a valid header,
/// object table and cross-reference offsets.
class PdfDocument {
  PdfDocument({this.title = '', this.producer = ''});

  static const double pageWidth = 595.28; // A4, points
  static const double pageHeight = 841.89;

  final String title;
  final String producer;

  final List<PdfPage> pages = [];
  final List<_Image> _images = [];

  PdfPage addPage() {
    final p = PdfPage._(this);
    pages.add(p);
    return p;
  }

  /// Registers a JPEG once; returns the resource name to draw it with.
  String addJpeg(Uint8List bytes, JpegInfo info) {
    final name = 'Im${_images.length + 1}';
    _images.add(_Image(name, bytes, info));
    return name;
  }

  Uint8List save(String creationDate) {
    final out = BytesBuilder(copy: false);
    final offsets = <int>[];
    void raw(String s) => out.add(latin1.encode(s));
    void obj(String body) {
      offsets.add(out.length);
      raw('${offsets.length} 0 obj\n$body\nendobj\n');
    }

    raw('%PDF-1.4\n');
    // Binary marker so transfer tools treat the file as binary.
    out.add([0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);

    // Fixed layout: 1 catalog, 2 pages, 3 info, 4-5 fonts, then images,
    // then a (page, content) pair per page.
    final firstImage = 6;
    final firstPage = firstImage + _images.length;
    final kids = [
      for (var i = 0; i < pages.length; i++) '${firstPage + i * 2} 0 R',
    ].join(' ');

    obj('<< /Type /Catalog /Pages 2 0 R >>');
    obj('<< /Type /Pages /Kids [$kids] /Count ${pages.length} >>');
    obj(
      '<< /Title ${pdfString(title)} /Producer ${pdfString(producer)} '
      '/CreationDate ${pdfString(creationDate)} >>',
    );
    obj(
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica '
      '/Encoding /WinAnsiEncoding >>',
    );
    obj(
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold '
      '/Encoding /WinAnsiEncoding >>',
    );
    for (final im in _images) {
      final cs = switch (im.info.components) {
        1 => '/DeviceGray',
        4 => '/DeviceCMYK',
        _ => '/DeviceRGB',
      };
      offsets.add(out.length);
      raw(
        '${offsets.length} 0 obj\n<< /Type /XObject /Subtype /Image '
        '/Width ${im.info.width} /Height ${im.info.height} '
        '/ColorSpace $cs /BitsPerComponent 8 /Filter /DCTDecode '
        '${im.info.components == 4 ? '/Decode [1 0 1 0 1 0 1 0] ' : ''}'
        '/Length ${im.bytes.length} >>\nstream\n',
      );
      out.add(im.bytes);
      raw('\nendstream\nendobj\n');
    }
    final xobjects = [
      for (var i = 0; i < _images.length; i++)
        '/${_images[i].name} ${firstImage + i} 0 R',
    ].join(' ');
    for (var i = 0; i < pages.length; i++) {
      final contentNo = firstPage + i * 2 + 1;
      obj(
        '<< /Type /Page /Parent 2 0 R '
        '/MediaBox [0 0 ${_n(pageWidth)} ${_n(pageHeight)}] '
        '/Resources << /Font << /F1 4 0 R /F2 5 0 R >> '
        '/XObject << $xobjects >> >> /Contents $contentNo 0 R >>',
      );
      final content = latin1.encode(pages[i]._ops.toString());
      offsets.add(out.length);
      raw('${offsets.length} 0 obj\n<< /Length ${content.length} >>\nstream\n');
      out.add(content);
      raw('\nendstream\nendobj\n');
    }

    final xref = out.length;
    final sb = StringBuffer()
      ..write('xref\n0 ${offsets.length + 1}\n')
      ..write('0000000000 65535 f \n');
    for (final o in offsets) {
      sb.write('${o.toString().padLeft(10, '0')} 00000 n \n');
    }
    sb
      ..write('trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R ')
      ..write('/Info 3 0 R >>\nstartxref\n$xref\n%%EOF\n');
    raw(sb.toString());
    return out.toBytes();
  }
}

class _Image {
  _Image(this.name, this.bytes, this.info);
  final String name;
  final Uint8List bytes;
  final JpegInfo info;
}

/// Drawing operations for one page. Coordinates are PDF points from the
/// bottom-left corner, as in the PDF itself.
class PdfPage {
  PdfPage._(this._doc);

  final PdfDocument _doc;
  final StringBuffer _ops = StringBuffer();

  int get number => _doc.pages.indexOf(this) + 1;

  void text(
    double x,
    double y,
    String s, {
    double size = 10,
    bool bold = false,
    double grey = 0,
  }) {
    _ops.write(
      'BT ${_n(grey)} g /${bold ? 'F2' : 'F1'} ${_n(size)} Tf '
      '${_n(x)} ${_n(y)} Td ${pdfString(s)} Tj ET\n',
    );
  }

  void line(
    double x1,
    double y1,
    double x2,
    double y2, {
    double width = 0.5,
    double grey = 0,
  }) {
    _ops.write(
      '${_n(grey)} G ${_n(width)} w ${_n(x1)} ${_n(y1)} m '
      '${_n(x2)} ${_n(y2)} l S\n',
    );
  }

  void rect(
    double x,
    double y,
    double w,
    double h, {
    double? fillGrey,
    double? strokeGrey,
    double width = 0.5,
  }) {
    final path = '${_n(x)} ${_n(y)} ${_n(w)} ${_n(h)} re';
    if (fillGrey != null && strokeGrey != null) {
      _ops.write(
        '${_n(fillGrey)} g ${_n(strokeGrey)} G ${_n(width)} w $path B\n',
      );
    } else if (fillGrey != null) {
      _ops.write('${_n(fillGrey)} g $path f\n');
    } else {
      _ops.write('${_n(strokeGrey ?? 0)} G ${_n(width)} w $path S\n');
    }
  }

  /// A filled rectangle in an RGB colour (0..1 each), for status chips.
  void fillRgb(
    double x,
    double y,
    double w,
    double h,
    (double, double, double) c,
  ) {
    _ops.write(
      '${_n(c.$1)} ${_n(c.$2)} ${_n(c.$3)} rg '
      '${_n(x)} ${_n(y)} ${_n(w)} ${_n(h)} re f\n',
    );
  }

  /// A polyline, rounded joins and caps — used for the signature.
  void polyline(List<(double, double)> pts, {double width = 1.2}) {
    if (pts.isEmpty) return;
    final sb = StringBuffer('0 G ${_n(width)} w 1 J 1 j ');
    sb.write('${_n(pts.first.$1)} ${_n(pts.first.$2)} m ');
    if (pts.length == 1) {
      // A dot: a zero-length segment with round caps draws as a disc.
      sb.write('${_n(pts.first.$1)} ${_n(pts.first.$2)} l ');
    }
    for (final p in pts.skip(1)) {
      sb.write('${_n(p.$1)} ${_n(p.$2)} l ');
    }
    sb.write('S 0 J 0 j\n');
    _ops.write(sb);
  }

  /// Draws [name] filling the box (x, y, w, h), turned upright according to
  /// its EXIF orientation. The caller sizes the box to the display aspect.
  ///
  /// shortcut: mirrored orientations (2, 4, 5, 7) are drawn as their
  /// unmirrored turn; rear cameras do not produce them. Add the four mirror
  /// matrices if front-camera photos are ever allowed.
  void image(
    String name,
    JpegInfo info,
    double x,
    double y,
    double w,
    double h,
  ) {
    final m = switch (info.orientation) {
      3 || 4 => [-w, 0.0, 0.0, -h, x + w, y + h],
      6 || 5 => [0.0, -h, w, 0.0, x, y + h],
      8 || 7 => [0.0, h, -w, 0.0, x + w, y],
      _ => [w, 0.0, 0.0, h, x, y],
    };
    _ops.write('q ${m.map(_n).join(' ')} cm /$name Do Q\n');
  }
}

/// Numbers as PDF wants them: no exponent, at most 3 decimals.
String _n(double v) {
  final r = (v * 1000).round() / 1000;
  if (r == r.roundToDouble()) return r.toInt().toString();
  return r.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');
}

/// A PDF literal string in WinAnsiEncoding. Bytes above 127 and the three
/// delimiters are escaped, so the content stream stays 7-bit clean.
String pdfString(String s) {
  final sb = StringBuffer('(');
  for (final b in toWinAnsi(s)) {
    if (b == 0x28 || b == 0x29 || b == 0x5C) {
      sb.write('\\${String.fromCharCode(b)}');
    } else if (b < 0x20 || b > 0x7E) {
      sb.write('\\${b.toRadixString(8).padLeft(3, '0')}');
    } else {
      sb.writeCharCode(b);
    }
  }
  sb.write(')');
  return sb.toString();
}

/// Unicode → WinAnsi (cp1252) bytes. Latin-1 maps to itself, which covers
/// the accented letters in Filipino and Spanish names (ñ, é). The currency
/// signs the base-14 fonts lack become their codes; anything else becomes
/// '?', which the report notes.
List<int> toWinAnsi(String s) {
  final out = <int>[];
  for (final rune in s.runes) {
    if (rune == 0x0A || rune == 0x0D || rune == 0x09) {
      out.add(0x20);
    } else if (rune >= 0x20 && rune <= 0x7E) {
      out.add(rune);
    } else if (rune >= 0xA0 && rune <= 0xFF) {
      out.add(rune);
    } else if (_cp1252Extras.containsKey(rune)) {
      out.add(_cp1252Extras[rune]!);
    } else if (rune == 0x20B9) {
      out.addAll(latin1.encode('Rs.'));
    } else if (rune == 0x20B1) {
      out.addAll(latin1.encode('PHP'));
    } else {
      out.add(0x3F);
    }
  }
  return out;
}

/// True when [s] holds a character the built-in fonts cannot print (Hindi,
/// Tamil, emoji…), which the PDF will show as '?'.
bool hasUnprintable(String s) => s.runes.any(
  (r) =>
      !(r == 0x0A || r == 0x0D || r == 0x09) &&
      !(r >= 0x20 && r <= 0x7E) &&
      !(r >= 0xA0 && r <= 0xFF) &&
      !_cp1252Extras.containsKey(r) &&
      r != 0x20B9 &&
      r != 0x20B1,
);

const _cp1252Extras = <int, int>{
  0x20AC: 0x80, 0x201A: 0x82, 0x0192: 0x83, 0x201E: 0x84, 0x2026: 0x85, //
  0x2020: 0x86, 0x2021: 0x87, 0x02C6: 0x88, 0x2030: 0x89, 0x0160: 0x8A,
  0x2039: 0x8B, 0x0152: 0x8C, 0x017D: 0x8E, 0x2018: 0x91, 0x2019: 0x92,
  0x201C: 0x93, 0x201D: 0x94, 0x2022: 0x95, 0x2013: 0x96, 0x2014: 0x97,
  0x02DC: 0x98, 0x2122: 0x99, 0x0161: 0x9A, 0x203A: 0x9B, 0x0153: 0x9C,
  0x017E: 0x9E, 0x0178: 0x9F,
};

/// Width of [s] in points, from the Adobe Helvetica / Helvetica-Bold font
/// metrics for printable ASCII. Other characters use the width of a digit,
/// which is close for the Latin-1 letters that reach here.
double textWidth(String s, double size, {bool bold = false}) {
  final table = bold ? _helveticaBold : _helvetica;
  var units = 0;
  for (final b in toWinAnsi(s)) {
    units += (b >= 32 && b <= 126) ? table[b - 32] : 556;
  }
  return units * size / 1000;
}

/// Greedy word wrap to [maxWidth] points. Words longer than a line are cut.
List<String> wrapText(
  String s,
  double size,
  double maxWidth, {
  bool bold = false,
}) {
  final lines = <String>[];
  for (final para in s.replaceAll('\r', '').split('\n')) {
    var line = '';
    for (var word in para.split(RegExp(r'\s+')).where((w) => w.isNotEmpty)) {
      while (textWidth(word, size, bold: bold) > maxWidth) {
        var cut = word.length - 1;
        while (cut > 1 &&
            textWidth(word.substring(0, cut), size, bold: bold) > maxWidth) {
          cut--;
        }
        if (line.isNotEmpty) {
          lines.add(line);
          line = '';
        }
        lines.add(word.substring(0, cut));
        word = word.substring(cut);
      }
      final candidate = line.isEmpty ? word : '$line $word';
      if (textWidth(candidate, size, bold: bold) <= maxWidth) {
        line = candidate;
      } else {
        lines.add(line);
        line = word;
      }
    }
    lines.add(line);
  }
  return lines;
}

// Advance widths, 1/1000 em, characters 32..126 (Adobe Core14 AFM).
const _helvetica = <int>[
  278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, //
  278, 556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278, 584, 584,
  584, 556, 1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556,
  833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278,
  278, 278, 469, 556, 333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222,
  500, 222, 833, 556, 556, 556, 556, 333, 500, 278, 556, 500, 722, 500, 500,
  500, 334, 260, 334, 584,
];

const _helveticaBold = <int>[
  278, 333, 474, 556, 556, 889, 722, 238, 333, 333, 389, 584, 278, 333, 278, //
  278, 556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 333, 333, 584, 584,
  584, 611, 975, 722, 722, 722, 722, 667, 611, 778, 722, 278, 556, 722, 611,
  833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 333,
  278, 333, 584, 556, 333, 556, 611, 556, 611, 556, 333, 611, 611, 278, 278,
  556, 278, 889, 611, 611, 611, 611, 389, 556, 333, 611, 556, 778, 556, 556,
  500, 389, 280, 389, 584,
];
