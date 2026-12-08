import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:visit_proof/domain/geo.dart';
import 'package:visit_proof/domain/visit.dart';

/// A site in Bengaluru and points a known distance from it. 0.001 degree of
/// latitude is 111.2 m anywhere on Earth.
const siteLat = 12.9716;
const siteLng = 77.5946;

final t0 = DateTime.utc(2026, 12, 8, 4, 30); // 10:00 IST

GeoFix fixAt({
  double dLat = 0,
  double dLng = 0,
  Duration after = Duration.zero,
  double? accuracy = 8,
  bool mocked = false,
}) => GeoFix(
  lat: siteLat + dLat,
  lng: siteLng + dLng,
  at: t0.add(after),
  accuracyM: accuracy,
  mocked: mocked,
);

PhotoEvidence photo(
  String id,
  PhotoStage stage,
  Duration after, {
  GeoFix? fix,
  bool noFix = false,
  String fileName = '',
  String caption = '',
}) => PhotoEvidence(
  id: id,
  stage: stage,
  fileName: fileName.isEmpty ? '$id.jpg' : fileName,
  sha256: 'ab' * 32,
  byteLength: 1000,
  capturedAt: t0.add(after),
  fix: noFix ? null : (fix ?? fixAt(after: after)),
  caption: caption,
);

Signature signature({
  Duration after = const Duration(minutes: 50),
  String name = 'Ramesh Kumar',
  double length = 1,
}) => Signature(
  strokes: [
    [(x: 0.1, y: 0.5), (x: 0.1 + length * 0.5, y: 0.4)],
    [(x: 0.2, y: 0.6), (x: 0.2 + length * 0.5, y: 0.7)],
  ],
  aspect: 3,
  signerName: name,
  signedAt: t0.add(after),
  fix: fixAt(after: after),
);

/// A visit with everything in order: checked in on site, one photo of each
/// stage taken on site in order, work described, signed last.
Visit goodVisit({bool explicitSite = true}) => Visit(
  id: 'v1',
  reportNo: 'SR-20261208-0001',
  createdAt: t0.subtract(const Duration(minutes: 5)),
  customerName: 'Ramesh Traders',
  customerPhone: '+91 98450 00000',
  siteAddress: '12 MG Road, Bengaluru',
  siteLat: explicitSite ? siteLat : null,
  siteLng: explicitSite ? siteLng : null,
  equipment: 'Split AC 1.5 t, SN 4471',
  visitType: VisitType.amc,
  complaint: 'Not cooling',
  workDone: 'Cleaned filters, topped up gas, tested 18 C at outlet.',
  technician: 'Suresh',
  firmName: 'CoolCare Services',
  checkIn: fixAt(),
  photos: [
    photo('p1', PhotoStage.before, const Duration(minutes: 2)),
    photo('p2', PhotoStage.after, const Duration(minutes: 45)),
  ],
  signature: signature(),
);

Uint8List fixture(String name) => File('test/fixtures/$name').readAsBytesSync();

/// Checks the parts of a PDF a reader relies on to open it at all: the
/// header, every xref offset landing on its object, startxref landing on the
/// xref table, and the trailer size.
void expectWellFormedPdf(Uint8List bytes) {
  final text = latin1.decode(bytes);
  expect(text.startsWith('%PDF-1.4\n'), isTrue);
  expect(text.trimRight().endsWith('%%EOF'), isTrue);

  final startxref = int.parse(
    RegExp(r'startxref\n(\d+)\n%%EOF').firstMatch(text)!.group(1)!,
  );
  expect(text.substring(startxref, startxref + 5), 'xref\n');

  final header = RegExp(r'xref\n0 (\d+)\n').matchAsPrefix(text, startxref)!;
  final size = int.parse(header.group(1)!);
  var pos = header.end;
  for (var i = 0; i < size; i++) {
    final entry = text.substring(pos, pos + 20);
    pos += 20;
    if (i == 0) {
      expect(entry, '0000000000 65535 f \n');
      continue;
    }
    expect(entry, matches(RegExp(r'^\d{10} 00000 n \n$')));
    final offset = int.parse(entry.substring(0, 10));
    expect(
      text.substring(offset, offset + '$i 0 obj'.length),
      '$i 0 obj',
      reason: 'xref entry $i must point at its object',
    );
  }
  expect(text, contains('/Size $size /Root 1 0 R'));
}

int countOf(String haystack, String needle) =>
    needle.allMatches(haystack).length;
