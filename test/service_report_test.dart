import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visit_proof/domain/proof_check.dart';
import 'package:visit_proof/domain/service_report.dart';
import 'package:visit_proof/domain/visit.dart';
import 'package:visit_proof/domain/visit_book.dart';

import 'support.dart';

const ist = Duration(hours: 5, minutes: 30);

Visit sealed(Visit v) {
  final b = VisitBook(
    visits: [v],
  ).complete(v.id, t0.add(const Duration(hours: 1)));
  return b.byId(v.id)!;
}

String render(Visit v, {Map<String, String> files = const {}}) {
  final bytes = buildServiceReport(
    visit: v,
    photoBytes: {for (final e in files.entries) e.key: fixture(e.value)},
    offset: ist,
    rules: const ProofRules(),
    generatedAt: t0.add(const Duration(hours: 2)),
  );
  expectWellFormedPdf(bytes);
  return latin1.decode(bytes);
}

void main() {
  test('a sealed report carries the facts, both photos, signature, digest', () {
    final v = sealed(goodVisit());
    final pdf = render(
      v,
      files: {'p1.jpg': 'plain.jpg', 'p2.jpg': 'rotated6.jpg'},
    );

    expect(pdf, contains('(CoolCare Services) Tj'));
    expect(pdf, contains('(SR-20261208-0001) Tj'));
    expect(pdf, contains('(Ramesh Traders) Tj'));
    expect(pdf, contains('(AMC visit) Tj'));
    expect(pdf, contains('(Split AC 1.5 t, SN 4471) Tj'));
    // 04:32 UTC is 10:02 IST.
    expect(pdf, contains('(Before 1   08 Dec 2026 10:02:00 +05:30) Tj'));
    expect(pdf, contains('(After 1   08 Dec 2026 10:45:00 +05:30) Tj'));
    expect(pdf, contains('12.971600, 77.594600'));
    expect(pdf, contains('(All checks passed.) Tj'));
    expect(pdf, contains('(${v.evidenceDigest}) Tj'));
    expect(pdf, contains('Digest ${v.evidenceDigest!.substring(0, 16)}...'));
    expect(pdf, contains('(Ramesh Kumar) Tj'));
    expect(pdf, isNot(contains('DRAFT')));
    // Two embedded photos, and two signature strokes drawn as vectors.
    expect(countOf(pdf, '/Subtype /Image'), 2);
    expect(countOf(pdf, ' l S 0 J 0 j'), 2);
    expect(pdf, contains('/Title (Service report SR-20261208-0001)'));
  });

  test('an unsealed visit is marked DRAFT and lists what is missing', () {
    final v = goodVisit().copyWith(photos: [], clearSignature: true);
    final pdf = render(v);
    expect(pdf, contains('DRAFT - visit not completed'));
    expect(pdf, contains('(MISSING) Tj'));
    expect(pdf, contains('No "before" photo taken.'));
    expect(pdf, contains('(Not signed.) Tj'));
    expect(pdf, contains('(None taken.) Tj'));
  });

  test('warnings are printed for the reader to weigh', () {
    final v = sealed(
      goodVisit().copyWith(
        photos: [
          photo('p1', PhotoStage.before, const Duration(minutes: 2)),
          photo(
            'p2',
            PhotoStage.after,
            const Duration(minutes: 45),
            fix: fixAt(dLat: 0.01, after: const Duration(minutes: 45)),
          ),
        ],
      ),
    );
    final pdf = render(v);
    expect(pdf, contains('(CHECK) Tj'));
    expect(pdf, contains('After photo 1 was taken 1.1 km from the site'));
  });

  test('a missing or broken photo becomes a placeholder, not a crash', () {
    final v = sealed(goodVisit());
    final pdf = render(v, files: {'p1.jpg': 'plain.jpg'});
    expect(pdf, contains('(Photo file not found on this phone) Tj'));
    expect(countOf(pdf, '/Subtype /Image'), 1);
  });

  test('many photos flow onto further pages with numbered footers', () {
    final photos = [
      for (var i = 0; i < 8; i++)
        photo(
          'b$i',
          PhotoStage.before,
          Duration(minutes: i),
          fileName: 'x.jpg',
        ),
      for (var i = 0; i < 8; i++)
        photo(
          'a$i',
          PhotoStage.after,
          Duration(minutes: 40 + i),
          fileName: 'x.jpg',
        ),
    ];
    final v = sealed(goodVisit().copyWith(photos: photos));
    final pdf = render(v, files: {'x.jpg': 'plain.jpg'});
    final pages = RegExp(r'/Count (\d+)').firstMatch(pdf)!.group(1)!;
    expect(int.parse(pages), greaterThanOrEqualTo(4));
    expect(pdf, contains('Page 1 of $pages'));
    expect(pdf, contains('Page $pages of $pages'));
    expect(pdf, contains('(Before 8   '));
    expect(pdf, contains('(After 8   '));
  });

  test('text the font cannot print is flagged on the report', () {
    final v = sealed(goodVisit().copyWith(customerName: 'राम ट्रेडर्स'));
    final pdf = render(v);
    expect(pdf, contains('could not be printed'));
  });

  group('record file', () {
    test('anyone can re-hash the evidence text and get the digest', () {
      final v = sealed(goodVisit());
      final record = jsonDecode(buildRecordJson(v)) as Map<String, Object?>;
      expect(record['format'], 'visit-proof-record');
      expect(record['reportNo'], v.reportNo);
      final rehash = sha256
          .convert(utf8.encode(record['evidence']! as String))
          .toString();
      expect(rehash, v.evidenceDigest);
      expect(record['evidenceDigest'], v.evidenceDigest);
      // The evidence holds every photo hash.
      expect(record['evidence'], contains('"sha256":"${'ab' * 32}"'));
    });
  });

  test('file name and share message', () {
    final v = sealed(goodVisit());
    expect(reportFileName(v, 'pdf'), 'SR-20261208-0001_Ramesh-Traders.pdf');
    expect(
      reportFileName(v.copyWith(customerName: '***'), 'json'),
      'SR-20261208-0001.json',
    );
    final m = shareMessage(v, ist);
    expect(
      m,
      startsWith('CoolCare Services - Service report SR-20261208-0001'),
    );
    expect(m, contains('1 before / 1 after photos, signed by Ramesh Kumar.'));
    expect(m, contains(v.evidenceDigest));
  });
}
