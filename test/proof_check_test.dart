import 'package:flutter_test/flutter_test.dart';
import 'package:visit_proof/domain/proof_check.dart';
import 'package:visit_proof/domain/visit.dart';

import 'support.dart';

const rules = ProofRules();

List<String> codes(Visit v, [ProofRules r = rules]) =>
    checkVisit(v, r).map((f) => f.code).toList();

void main() {
  test('a visit done properly raises nothing and can be completed', () {
    final f = checkVisit(goodVisit(), rules);
    expect(f, isEmpty);
    expect(canComplete(f), isTrue);
  });

  group('blockers', () {
    test('every required piece is a blocker when missing', () {
      final v = goodVisit().copyWith(
        customerName: ' ',
        workDone: '',
        photos: [],
        clearSignature: true,
      );
      final f = checkVisit(v, rules);
      expect(
        f.where((x) => x.severity == Severity.blocker).map((x) => x.code),
        containsAll([
          'no-customer',
          'no-before',
          'no-after',
          'no-work',
          'no-signature',
        ]),
      );
      expect(canComplete(f), isFalse);
    });

    test('only "before" photos is not enough', () {
      final v = goodVisit().copyWith(
        photos: [photo('p1', PhotoStage.before, const Duration(minutes: 1))],
      );
      expect(codes(v), contains('no-after'));
      expect(codes(v), isNot(contains('no-before')));
    });

    test('a dot or a dash is not a signature', () {
      final v = goodVisit().copyWith(signature: signature(length: 0.2));
      expect(codes(v), contains('signature-too-short'));
    });

    test('the signer must be named', () {
      final v = goodVisit().copyWith(signature: signature(name: '  '));
      expect(codes(v), contains('no-signer'));
    });
  });

  group('location warnings', () {
    test('a photo 0.003 deg (~333 m) from the site is flagged', () {
      final v = goodVisit().copyWith(
        photos: [
          photo('p1', PhotoStage.before, const Duration(minutes: 2)),
          photo(
            'p2',
            PhotoStage.after,
            const Duration(minutes: 45),
            fix: fixAt(dLat: 0.003, after: const Duration(minutes: 45)),
          ),
        ],
      );
      final f = checkVisit(v, rules).single;
      expect(f.code, 'photo-far');
      expect(f.severity, Severity.warning);
      expect(f.message, contains('After photo 1'));
      expect(f.message, contains('334 m'));
    });

    test('the same photo passes with a 500 m radius', () {
      final v = goodVisit().copyWith(
        photos: [
          photo('p1', PhotoStage.before, const Duration(minutes: 2)),
          photo(
            'p2',
            PhotoStage.after,
            const Duration(minutes: 45),
            fix: fixAt(dLat: 0.003, after: const Duration(minutes: 45)),
          ),
        ],
      );
      expect(codes(v, const ProofRules(siteRadiusM: 500)), isEmpty);
    });

    test('photo with no location, poor accuracy, no accuracy, mock', () {
      final v = goodVisit().copyWith(
        photos: [
          photo(
            'p1',
            PhotoStage.before,
            const Duration(minutes: 1),
            noFix: true,
          ),
          photo(
            'p2',
            PhotoStage.before,
            const Duration(minutes: 2),
            fix: fixAt(accuracy: 120, after: const Duration(minutes: 2)),
          ),
          photo(
            'p3',
            PhotoStage.after,
            const Duration(minutes: 40),
            fix: fixAt(accuracy: null, after: const Duration(minutes: 40)),
          ),
          photo(
            'p4',
            PhotoStage.after,
            const Duration(minutes: 41),
            fix: fixAt(mocked: true, after: const Duration(minutes: 41)),
          ),
        ],
      );
      expect(
        codes(v),
        containsAll([
          'photo-no-fix',
          'photo-imprecise',
          'photo-no-accuracy',
          'photo-mocked',
        ]),
      );
      final msgs = checkVisit(v, rules).map((f) => f.message).join('\n');
      expect(msgs, contains('Before photo 1 has no location'));
      expect(
        msgs,
        contains('Before photo 2 location is only accurate to 120 m'),
      );
      expect(msgs, contains('After photo 2 location came from a mock'));
    });

    test('a location taken long before the photo is stale', () {
      final v = goodVisit().copyWith(
        photos: [
          photo(
            'p1',
            PhotoStage.before,
            const Duration(minutes: 30),
            fix: fixAt(after: const Duration(minutes: 2)),
          ),
          photo('p2', PhotoStage.after, const Duration(minutes: 45)),
        ],
      );
      expect(codes(v), ['photo-stale-fix']);
    });

    test('check-in far from given site coordinates, or mocked', () {
      final v = goodVisit().copyWith(checkIn: fixAt(dLng: 0.01, mocked: true));
      expect(codes(v), containsAll(['check-in-far', 'check-in-mocked']));
    });

    test('no check-in is a warning, not a blocker', () {
      final v = Visit.fromJson({...goodVisit().toJson(), 'checkIn': null});
      final f = checkVisit(v, rules);
      expect(f.map((x) => x.code), ['no-check-in']);
      expect(canComplete(f), isTrue);
    });
  });

  group('site reference', () {
    test('explicit site, then check-in, then first located before photo', () {
      expect(siteReference(goodVisit())!.source, 'site coordinates');
      final noSite = goodVisit(explicitSite: false);
      expect(siteReference(noSite)!.source, 'check-in');
      final noCheckIn = Visit.fromJson({...noSite.toJson(), 'checkIn': null});
      expect(siteReference(noCheckIn)!.source, 'first before photo');
      final nothing = noCheckIn.copyWith(photos: []);
      expect(siteReference(nothing), isNull);
    });

    test('without site coordinates photos are measured from check-in', () {
      final v = goodVisit(
        explicitSite: false,
      ).copyWith(checkIn: fixAt(dLat: 0.002));
      // Photos sit at the site, 222 m from where the technician checked in.
      expect(codes(v), ['photo-far', 'photo-far']);
      expect(distanceFromSite(v, fixAt()), closeTo(222.4, 0.5));
    });
  });

  group('order of events', () {
    test('after photo earlier than before photo', () {
      final v = goodVisit().copyWith(
        photos: [
          photo('p1', PhotoStage.before, const Duration(minutes: 30)),
          photo('p2', PhotoStage.after, const Duration(minutes: 20)),
        ],
      );
      expect(codes(v), contains('after-before-order'));
    });

    test('signature before the last after photo', () {
      final v = goodVisit().copyWith(
        signature: signature(after: const Duration(minutes: 30)),
      );
      expect(codes(v), ['signed-before-work']);
    });

    test('photo before check-in', () {
      final v = goodVisit().copyWith(
        checkIn: fixAt(after: const Duration(minutes: 10)),
      );
      expect(codes(v), ['photo-before-check-in']);
    });
  });

  test('photos are numbered within their stage', () {
    final n = photoNumbers([
      photo('a', PhotoStage.before, Duration.zero),
      photo('b', PhotoStage.after, Duration.zero),
      photo('c', PhotoStage.before, Duration.zero),
    ]);
    expect(n, {'a': 1, 'b': 1, 'c': 2});
  });

  test('rules from JSON are clamped to sane ranges', () {
    final r = ProofRules.fromJson({
      'siteRadiusM': 1,
      'maxAccuracyM': 999999,
      'maxFixAgeMin': 30,
    });
    expect(r.siteRadiusM, 10);
    expect(r.maxAccuracyM, 5000);
    expect(r.maxFixAge, const Duration(minutes: 30));
    expect(ProofRules.fromJson(null).siteRadiusM, 150);
  });
}
