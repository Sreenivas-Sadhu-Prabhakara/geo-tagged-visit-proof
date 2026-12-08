import 'dart:convert';
import 'dart:typed_data';

import 'geo.dart';
import 'jpeg.dart';
import 'pdf.dart';
import 'proof_check.dart';
import 'stamps.dart';
import 'visit.dart';
import 'visit_book.dart';

const appName = 'Visit Proof';
const _producer = 'Visit Proof (Open MSME, MIT)';

/// The words the customer is shown above the signature pad, and printed above
/// their signature on the report. Kept in one place so the two never differ.
const acceptanceStatement =
    'I confirm the technician visited and the work described in this report '
    'was carried out.';

const _margin = 40.0;
const _top = PdfDocument.pageHeight - _margin;
const _bottom = _margin + 22; // room for the footer
const _width = PdfDocument.pageWidth - 2 * _margin;

/// Lays out the service report for [visit] and returns the PDF bytes.
///
/// [photoBytes] maps each photo's file name to its JPEG; a missing or
/// unreadable photo becomes a labelled placeholder rather than a failure.
/// [offset] is the time zone the times are printed in.
Uint8List buildServiceReport({
  required Visit visit,
  required Map<String, Uint8List> photoBytes,
  required Duration offset,
  required ProofRules rules,
  required DateTime generatedAt,
}) {
  final doc = PdfDocument(
    title: 'Service report ${visit.reportNo}',
    producer: _producer,
  );
  final l = _Layout(doc);
  String stamp(DateTime t) => formatStamp(t, offset);

  // --- heading ---
  final firm = visit.firmName.trim().isEmpty
      ? 'Service report'
      : visit.firmName;
  l.page.text(_margin, l.y - 16, firm, size: 16, bold: true);
  final no = visit.reportNo;
  l.page.text(
    _margin + _width - textWidth(no, 12, bold: true),
    l.y - 14,
    no,
    size: 12,
    bold: true,
  );
  l.y -= 24;
  l.page.text(_margin, l.y - 10, 'SERVICE REPORT', size: 9, grey: 0.4);
  l.y -= 16;
  if (!visit.isSealed) {
    l.page.fillRgb(_margin, l.y - 18, _width, 18, (0.99, 0.91, 0.85));
    l.page.text(
      _margin + 6,
      l.y - 13,
      'DRAFT - visit not completed; evidence not sealed.',
      size: 9,
      bold: true,
    );
    l.y -= 24;
  }
  l.page.line(_margin, l.y, _margin + _width, l.y, width: 1);
  l.y -= 10;

  // --- the visit ---
  final site = siteReference(visit);
  final rows = <(String, String)>[
    ('Customer', visit.customerName),
    if (visit.customerPhone.isNotEmpty) ('Phone', visit.customerPhone),
    ('Site address', visit.siteAddress.isEmpty ? '-' : visit.siteAddress),
    (
      'Site location',
      visit.hasExplicitSite
          ? formatLatLng(visit.siteLat!, visit.siteLng!)
          : 'Not given by the office; measured from the '
                '${site?.source ?? 'first located photo'}.',
    ),
    if (visit.equipment.isNotEmpty) ('Equipment', visit.equipment),
    ('Visit type', visit.visitType.label),
    ('Technician', visit.technician.isEmpty ? '-' : visit.technician),
    ('Checked in', _fixLine(visit, visit.checkIn, stamp) ?? 'No check-in'),
    (
      'Completed',
      visit.completedAt == null ? 'Not completed' : stamp(visit.completedAt!),
    ),
    if (visit.checkIn != null && visit.completedAt != null)
      (
        'Time on site',
        formatSpan(visit.completedAt!.difference(visit.checkIn!.at)),
      ),
    if (visit.complaint.isNotEmpty) ('Complaint', visit.complaint),
    ('Work done', visit.workDone.isEmpty ? '-' : visit.workDone),
  ];
  for (final (label, value) in rows) {
    l.keyValue(label, value);
  }

  // --- photos ---
  final numbers = photoNumbers(visit.photos);
  for (final stage in PhotoStage.values) {
    final photos = visit.photosOf(stage);
    l.heading(
      '${stage.label} photos (${photos.length})',
      keepWith: photos.isEmpty ? 30 : _photoCellHeight(visit, photos.first),
    );
    if (photos.isEmpty) {
      l.paragraph('None taken.', grey: 0.4);
      continue;
    }
    for (var i = 0; i < photos.length; i += 2) {
      final pair = photos.skip(i).take(2).toList();
      final heights = [for (final p in pair) _photoCellHeight(visit, p)];
      final rowH = heights.reduce((a, b) => a > b ? a : b);
      l.ensure(rowH);
      for (var k = 0; k < pair.length; k++) {
        _photoCell(
          l,
          doc,
          visit,
          pair[k],
          numbers[pair[k].id]!,
          photoBytes[pair[k].fileName],
          _margin + k * (_cellW + _gap),
          stamp,
        );
      }
      l.y -= rowH;
    }
  }

  // --- checks ---
  final findings = checkVisit(visit, rules);
  final warnings = findings.where((f) => f.severity == Severity.warning);
  final blockers = findings.where((f) => f.severity == Severity.blocker);
  l.heading('Location and time checks');
  l.paragraph(
    'Measured against the ${site?.source ?? 'site (no location known)'}. '
    'Limits: ${rules.siteRadiusM} m from site, ${rules.maxAccuracyM} m GPS '
    'accuracy, location within ${rules.maxFixAge.inMinutes} min of the photo.',
    grey: 0.35,
    size: 8.5,
  );
  if (warnings.isEmpty && blockers.isEmpty) {
    l.paragraph('All checks passed.', bold: true);
  }
  for (final f in [...blockers, ...warnings]) {
    l.bullet(
      f.severity == Severity.blocker ? 'MISSING' : 'CHECK',
      f.message,
      f.severity == Severity.blocker ? (0.85, 0.2, 0.15) : (0.9, 0.6, 0.1),
    );
  }

  // --- signature ---
  l.heading('Customer acceptance');
  final sig = visit.signature;
  if (sig == null) {
    l.paragraph('Not signed.', grey: 0.4);
  } else {
    l.paragraph(acceptanceStatement, size: 9);
    const boxW = 220.0;
    final boxH = (boxW / sig.aspect).clamp(50.0, 120.0);
    l.ensure(boxH + 8);
    final top = l.y - 4;
    l.page.rect(_margin, top - boxH, boxW, boxH, strokeGrey: 0.7);
    for (final stroke in sig.strokes) {
      l.page.polyline([
        for (final p in stroke) (_margin + p.x * boxW, top - p.y * boxH),
      ]);
    }
    final tx = _margin + boxW + 16;
    var ty = top - 12;
    for (final line in [
      ('Signed by', sig.signerName),
      ('Signed at', stamp(sig.signedAt)),
      ('Location', _fixLine(visit, sig.fix, null) ?? 'No location'),
    ]) {
      l.page.text(tx, ty, line.$1, size: 8, grey: 0.4);
      ty -= 11;
      for (final w in wrapText(line.$2, 10, _width - boxW - 16)) {
        l.page.text(tx, ty, w, size: 10);
        ty -= 13;
      }
      ty -= 3;
    }
    l.y = (top - boxH < ty ? top - boxH : ty) - 6;
  }

  // --- integrity ---
  l.heading('Integrity');
  if (visit.evidenceDigest != null) {
    l.paragraph(
      'Evidence digest (SHA-256 of the sealed visit record, including the '
      'SHA-256 of every photo):',
      size: 8.5,
      grey: 0.35,
    );
    l.paragraph(visit.evidenceDigest!, size: 8.5, bold: true);
    l.paragraph(
      'The record file shared with this report holds the exact text that was '
      'hashed, so any change to it after completion shows as a different digest.',
      size: 8.5,
      grey: 0.35,
    );
  } else {
    l.paragraph('Not sealed - no digest yet.', grey: 0.4);
  }
  final texts = [
    visit.customerName,
    visit.siteAddress,
    visit.equipment,
    visit.complaint,
    visit.workDone,
    visit.technician,
    visit.firmName,
    sig?.signerName ?? '',
    for (final p in visit.photos) p.caption,
  ];
  if (texts.any(hasUnprintable)) {
    l.paragraph(
      "Some characters could not be printed in this PDF's font and are shown "
      'as "?". The record file keeps the original text exactly.',
      size: 8.5,
      grey: 0.35,
    );
  }
  l.paragraph(
    'Times are phone time at $appName capture, shown at UTC${formatOffset(offset)}. '
    'Locations are as reported by the phone. Generated ${stamp(generatedAt)}.',
    size: 8,
    grey: 0.45,
  );

  // --- footer on every page, now the page count is known ---
  final digest = visit.evidenceDigest;
  for (final p in doc.pages) {
    final left =
        '${visit.reportNo}   Page ${p.number} of ${doc.pages.length}'
        '${digest == null ? '   DRAFT' : '   Digest ${digest.substring(0, 16)}...'}';
    p.line(_margin, _margin + 12, _margin + _width, _margin + 12, grey: 0.75);
    p.text(_margin, _margin, left, size: 7.5, grey: 0.4);
    const right = '$appName - Open MSME';
    p.text(
      _margin + _width - textWidth(right, 7.5),
      _margin,
      right,
      size: 7.5,
      grey: 0.4,
    );
  }

  return doc.save(pdfDate(generatedAt));
}

/// The record file that travels with the PDF. `evidence` is the exact text
/// the digest was computed over, kept as a string so it can be re-hashed
/// byte for byte by anyone (`jq -j .evidence | shasum -a 256`).
String buildRecordJson(Visit visit) {
  final evidence = jsonEncode(visit.evidenceJson());
  return const JsonEncoder.withIndent('  ').convert({
    'format': 'visit-proof-record',
    'version': 1,
    'reportNo': visit.reportNo,
    'evidenceDigest': visit.evidenceDigest,
    'evidence': evidence,
    'handoffs': [for (final h in visit.handoffs) h.toUtc().toIso8601String()],
  });
}

/// The message that goes with the files in the share sheet.
String shareMessage(Visit v, Duration offset) {
  final when = v.completedAt == null
      ? 'not completed'
      : 'completed ${formatStamp(v.completedAt!, offset)}';
  final firm = v.firmName.isEmpty ? '' : '${v.firmName} - ';
  return '${firm}Service report ${v.reportNo} for ${v.customerName}, $when. '
      '${v.photosOf(PhotoStage.before).length} before / '
      '${v.photosOf(PhotoStage.after).length} after photos, '
      '${v.signature == null ? 'not signed' : 'signed by ${v.signature!.signerName}'}.'
      '${v.evidenceDigest == null ? '' : ' Digest ${v.evidenceDigest}'}';
}

/// File name for the PDF: `SR-20261208-0007_Ramesh-Traders.pdf`.
String reportFileName(Visit v, String ext) {
  final who = v.customerName
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final tail = who.isEmpty
      ? ''
      : '_${who.length > 30 ? who.substring(0, 30) : who}';
  return '${v.reportNo}$tail.$ext';
}

String? _fixLine(Visit v, GeoFix? fix, String Function(DateTime)? stamp) {
  if (fix == null || !fix.isValid) return null;
  final parts = <String>[
    if (stamp != null) stamp(fix.at),
    formatLatLng(fix.lat, fix.lng),
    if (fix.accuracyM != null) '+/-${fix.accuracyM!.round()} m',
  ];
  final d = v.hasExplicitSite ? distanceFromSite(v, fix) : null;
  if (d != null) parts.add('${formatDistance(d)} from site');
  if (fix.mocked) parts.add('MOCK LOCATION');
  return parts.join('  |  ');
}

const _gap = 15.0;
const _cellW = (_width - _gap) / 2;
const _imageH = 170.0;
const _captionLine = 10.0;

double _photoCellHeight(Visit v, PhotoEvidence p) {
  final captionLines = p.caption.isEmpty
      ? 0
      : wrapText(p.caption, 8, _cellW).length;
  return _imageH + 6 + (4 + captionLines) * _captionLine + 10;
}

void _photoCell(
  _Layout l,
  PdfDocument doc,
  Visit v,
  PhotoEvidence p,
  int n,
  Uint8List? bytes,
  double x,
  String Function(DateTime) stamp,
) {
  final top = l.y;
  final info = bytes == null ? null : readJpegInfo(bytes);
  if (bytes != null && info != null) {
    final aspect = info.displayWidth / info.displayHeight;
    var w = _cellW;
    var h = w / aspect;
    if (h > _imageH) {
      h = _imageH;
      w = h * aspect;
    }
    final name = doc.addJpeg(bytes, info);
    l.page.rect(x, top - _imageH, _cellW, _imageH, fillGrey: 0.95);
    l.page.image(
      name,
      info,
      x + (_cellW - w) / 2,
      top - _imageH + (_imageH - h) / 2,
      w,
      h,
    );
  } else {
    l.page.rect(
      x,
      top - _imageH,
      _cellW,
      _imageH,
      fillGrey: 0.93,
      strokeGrey: 0.7,
    );
    l.page.text(
      x + 10,
      top - _imageH / 2,
      bytes == null
          ? 'Photo file not found on this phone'
          : 'Photo is not a readable JPEG',
      size: 9,
      grey: 0.4,
    );
  }
  var y = top - _imageH - 6 - 8;
  l.page.text(
    x,
    y,
    '${p.stage.label} $n   ${stamp(p.capturedAt)}',
    size: 8,
    bold: true,
  );
  y -= _captionLine;
  final fix = p.fix;
  if (fix == null || !fix.isValid) {
    l.page.text(x, y, 'No location', size: 8);
  } else {
    final d = distanceFromSite(v, fix);
    final where = [
      formatLatLng(fix.lat, fix.lng),
      if (fix.accuracyM != null) '+/-${fix.accuracyM!.round()} m',
      if (d != null) '${formatDistance(d)} from site',
      if (fix.mocked) 'MOCK',
    ].join('  ');
    l.page.text(x, y, where, size: 8);
  }
  y -= _captionLine;
  l.page.text(
    x,
    y,
    'SHA-256 ${p.sha256.substring(0, 32)}',
    size: 7,
    grey: 0.35,
  );
  y -= _captionLine;
  l.page.text(x, y, '        ${p.sha256.substring(32)}', size: 7, grey: 0.35);
  for (final c
      in p.caption.isEmpty
          ? const <String>[]
          : wrapText(p.caption, 8, _cellW)) {
    y -= _captionLine;
    l.page.text(x, y, c, size: 8, grey: 0.2);
  }
}

/// A cursor running down the page, starting a new page when it must.
class _Layout {
  _Layout(this.doc) : page = doc.addPage();

  final PdfDocument doc;
  PdfPage page;
  double y = _top;

  void ensure(double height) {
    if (y - height < _bottom) {
      page = doc.addPage();
      y = _top;
    }
  }

  /// [keepWith] is the height of what must follow on the same page, so a
  /// heading is never left alone at the foot of a page.
  void heading(String s, {double keepWith = 30}) {
    ensure(40 + keepWith);
    y -= 14;
    page.text(_margin, y - 11, s, size: 12, bold: true);
    y -= 15;
    page.line(_margin, y, _margin + _width, y, grey: 0.8);
    y -= 8;
  }

  void paragraph(
    String s, {
    double size = 10,
    double grey = 0,
    bool bold = false,
  }) {
    final lh = size * 1.35;
    for (final line in wrapText(s, size, _width, bold: bold)) {
      ensure(lh);
      page.text(_margin, y - size, line, size: size, grey: grey, bold: bold);
      y -= lh;
    }
    y -= 3;
  }

  void keyValue(String label, String value) {
    const labelW = 105.0;
    final lines = wrapText(value, 10, _width - labelW);
    var first = true;
    for (final line in lines) {
      ensure(14);
      if (first) page.text(_margin, y - 10, label, size: 9, grey: 0.4);
      page.text(
        _margin + labelW,
        y - 10,
        line,
        size: 10,
        bold: first && label == 'Customer',
      );
      y -= 14;
      first = false;
    }
    y -= 2;
  }

  void bullet(String tag, String text, (double, double, double) colour) {
    final tagW = textWidth(tag, 7, bold: true) + 8;
    final lines = wrapText(text, 9.5, _width - 60);
    ensure(lines.length * 13 + 4);
    page.fillRgb(_margin, y - 11, tagW, 11, colour);
    page.text(_margin + 4, y - 8.5, tag, size: 7, bold: true, grey: 1);
    for (final line in lines) {
      page.text(_margin + 60, y - 9.5, line, size: 9.5);
      y -= 13;
    }
    y -= 3;
  }
}

/// For the screens: whether this visit's stored digest still matches.
bool sealIntact(Visit v) => v.isSealed && digestMatches(v);
