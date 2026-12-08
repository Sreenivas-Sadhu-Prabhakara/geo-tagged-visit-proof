import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:visit_proof/domain/proof_check.dart';
import 'package:visit_proof/domain/visit.dart';
import 'package:visit_proof/domain/visit_book.dart';

import 'support.dart';

const ist = Duration(hours: 5, minutes: 30);

(VisitBook, Visit) openOne(VisitBook b, String id) => b.open(
  id: id,
  now: t0,
  offset: ist,
  customerName: '  Ramesh Traders ',
  siteLat: siteLat,
  siteLng: siteLng,
);

/// Fills an opened visit with what [goodVisit] has.
VisitBook fill(VisitBook b, String id) => b.edit(
  id,
  (v) => v.copyWith(
    workDone: 'Done',
    checkIn: fixAt(),
    photos: goodVisit().photos,
    signature: signature(),
  ),
);

void main() {
  group('opening visits', () {
    test('report numbers run on and carry firm, technician, local date', () {
      var b = VisitBook.empty.copyWith(
        settings: const Settings(
          firmName: 'CoolCare',
          technician: 'Suresh',
          reportPrefix: 'amc',
        ),
      );
      final (b1, v1) = openOne(b, 'a');
      final (b2, v2) = openOne(b1, 'b');
      b = b2;
      expect(v1.reportNo, 'AMC-20261208-0001');
      expect(v2.reportNo, 'AMC-20261208-0002');
      expect(v1.customerName, 'Ramesh Traders');
      expect(v1.firmName, 'CoolCare');
      expect(v1.technician, 'Suresh');
      expect(b.nextSeq, 3);
      expect(b.visits.length, 2);
    });

    test('prefix is cleaned', () {
      expect(sanitizePrefix('s/r 1'), 'SR1');
      expect(sanitizePrefix('---'), 'SR');
      expect(sanitizePrefix('abcdefghij'), 'ABCDEF');
    });
  });

  group('sealing', () {
    test('completion is refused while anything required is missing', () {
      final (b, v) = openOne(VisitBook.empty, 'a');
      expect(
        () => b.complete(v.id, t0),
        throwsA(
          isA<CompletionRefused>().having(
            (e) => e.blockers.map((f) => f.code),
            'codes',
            containsAll(['no-before', 'no-after', 'no-work', 'no-signature']),
          ),
        ),
      );
    });

    test('a completed visit is sealed with a digest and refuses edits', () {
      final (b0, v) = openOne(VisitBook.empty, 'a');
      final now = t0.add(const Duration(hours: 1));
      final b = fill(b0, v.id).complete(v.id, now);
      final sealed = b.byId(v.id)!;
      expect(sealed.isSealed, isTrue);
      expect(sealed.completedAt, now);
      expect(sealed.evidenceDigest, hasLength(64));
      expect(digestMatches(sealed), isTrue);
      expect(sealed.status, VisitStatus.awaitingHandoff);

      expect(
        () => b.edit(v.id, (x) => x.copyWith(workDone: 'changed')),
        throwsA(isA<SealedVisitError>()),
      );
      expect(
        () => b.addPhoto(v.id, photo('x', PhotoStage.after, Duration.zero)),
        throwsA(isA<SealedVisitError>()),
      );
      expect(() => b.complete(v.id, now), throwsA(isA<SealedVisitError>()));
    });

    test('the digest survives a save and reload, and catches tampering', () {
      final (b0, v) = openOne(VisitBook.empty, 'a');
      final b = fill(b0, v.id).complete(v.id, t0.add(const Duration(hours: 1)));
      final reloaded = VisitBook.fromJson(
        (jsonDecode(jsonEncode(b.toJson())) as Map).cast<String, Object?>(),
      );
      final r = reloaded.byId(v.id)!;
      expect(digestMatches(r), isTrue);
      expect(r.evidenceDigest, b.byId(v.id)!.evidenceDigest);

      // Someone edits the stored file by hand.
      final json = b.toJson();
      final visits = (json['visits'] as List).cast<Map<String, Object?>>();
      visits.first['workDone'] = 'Replaced compressor';
      final tampered = VisitBook.fromJson(
        (jsonDecode(jsonEncode(json)) as Map).cast<String, Object?>(),
      ).byId(v.id)!;
      expect(digestMatches(tampered), isFalse);
    });

    test('hand-offs move a visit out of the outbox and keep the seal', () {
      final (b0, v) = openOne(VisitBook.empty, 'a');
      var b = fill(b0, v.id).complete(v.id, t0.add(const Duration(hours: 1)));
      expect(b.outbox.map((x) => x.id), [v.id]);
      b = b.recordHandoff(v.id, t0.add(const Duration(hours: 3)));
      final x = b.byId(v.id)!;
      expect(x.status, VisitStatus.handedOff);
      expect(x.handoffs, [t0.add(const Duration(hours: 3))]);
      expect(digestMatches(x), isTrue);
      expect(b.outbox, isEmpty);
    });

    test('hand-off of an open visit is ignored', () {
      final (b0, v) = openOne(VisitBook.empty, 'a');
      expect(b0.recordHandoff(v.id, t0).byId(v.id)!.handoffs, isEmpty);
    });
  });

  group('storage format', () {
    test('ordered: open, then outbox, then sent; newest first in each', () {
      var (b, a) = openOne(VisitBook.empty, 'a');
      b = fill(b, a.id).complete(a.id, t0);
      final (b2, c) = b.open(
        id: 'c',
        now: t0.add(const Duration(days: 1)),
        offset: ist,
        customerName: 'C',
      );
      final (b3, d) = b2.open(
        id: 'd',
        now: t0.add(const Duration(days: 2)),
        offset: ist,
        customerName: 'D',
      );
      expect(b3.ordered.map((v) => v.id), [d.id, c.id, a.id]);
    });

    test('round-trips settings, visits and every field', () {
      final b = VisitBook(
        settings: const Settings(
          firmName: 'F',
          technician: 'T',
          reportPrefix: 'X',
          rules: ProofRules(siteRadiusM: 300),
        ),
        nextSeq: 9,
        visits: [goodVisit()],
      );
      final back = VisitBook.fromJson(
        (jsonDecode(jsonEncode(b.toJson())) as Map).cast<String, Object?>(),
      );
      expect(back.settings.rules.siteRadiusM, 300);
      expect(back.settings.reportPrefix, 'X');
      expect(back.nextSeq, 9);
      expect(
        jsonEncode(back.visits.single.toJson()),
        jsonEncode(goodVisit().toJson()),
      );
    });

    test('a lost counter never reissues a report number', () {
      final json = VisitBook(visits: [goodVisit(), goodVisit()]).toJson()
        ..['nextSeq'] = 1;
      expect(VisitBook.fromJson(json).nextSeq, 3);
    });

    test('refuses other files and newer formats', () {
      expect(
        () => VisitBook.fromJson({'format': 'something-else'}),
        throwsFormatException,
      );
      expect(
        () => VisitBook.fromJson({'format': 'visit-proof', 'version': 99}),
        throwsFormatException,
      );
    });

    test('signature points are stored to 4 decimals', () {
      final s = Signature(
        strokes: [
          [(x: 0.123456, y: 0.987654)],
        ],
        aspect: 2,
        signerName: 'A',
        signedAt: t0,
      );
      final back = Signature.fromJson(
        (jsonDecode(jsonEncode(s.toJson())) as Map).cast<String, Object?>(),
      );
      expect(back.strokes.single.single, (x: 0.1235, y: 0.9877));
    });
  });
}
