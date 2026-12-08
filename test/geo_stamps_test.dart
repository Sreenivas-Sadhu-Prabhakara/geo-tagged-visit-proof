import 'package:flutter_test/flutter_test.dart';
import 'package:visit_proof/domain/geo.dart';
import 'package:visit_proof/domain/stamps.dart';

void main() {
  group('distanceMetres', () {
    test('same point is zero', () {
      expect(distanceMetres(12.97, 77.59, 12.97, 77.59), 0);
    });

    test('0.001 degree of latitude is about 111 m', () {
      expect(
        distanceMetres(12.9716, 77.5946, 12.9726, 77.5946),
        closeTo(111.2, 0.2),
      );
    });

    test('longitude shrinks with cos(latitude): Manila at 14.6 N', () {
      final d = distanceMetres(14.5995, 120.9842, 14.5995, 120.9852);
      expect(d, closeTo(111.2 * 0.9677, 0.3));
    });

    test('Bengaluru to Chennai is about 290 km', () {
      final d = distanceMetres(12.9716, 77.5946, 13.0827, 80.2707);
      expect(d / 1000, closeTo(290, 5));
    });
  });

  group('coordinates', () {
    test('0,0 and out-of-range points are not valid fixes', () {
      expect(isValidCoordinate(0, 0), isFalse);
      expect(isValidCoordinate(91, 10), isFalse);
      expect(isValidCoordinate(10, -181), isFalse);
      expect(isValidCoordinate(double.nan, 10), isFalse);
      expect(isValidCoordinate(10.3157, 123.8854), isTrue);
    });

    test('parseLatLng takes comma or space separated pairs', () {
      expect(parseLatLng('12.9716, 77.5946'), (lat: 12.9716, lng: 77.5946));
      expect(parseLatLng(' 10.3157 123.8854 '), (lat: 10.3157, lng: 123.8854));
      expect(parseLatLng('-33.8,151.2'), (lat: -33.8, lng: 151.2));
      expect(parseLatLng('12.97'), isNull);
      expect(parseLatLng('north, east'), isNull);
      expect(parseLatLng('95, 10'), isNull);
    });

    test('formatting', () {
      expect(formatLatLng(12.9716, 77.5946), '12.971600, 77.594600');
      expect(formatDistance(23.4), '23 m');
      expect(formatDistance(999.4), '999 m');
      expect(formatDistance(1450), '1.4 km');
    });

    test('GeoFix survives JSON', () {
      final f = GeoFix(
        lat: 14.5995,
        lng: 120.9842,
        at: DateTime.utc(2026, 1, 2, 3, 4, 5),
        accuracyM: 6.5,
        mocked: true,
      );
      final back = GeoFix.fromJson(f.toJson());
      expect(back.lat, f.lat);
      expect(back.lng, f.lng);
      expect(back.at, f.at);
      expect(back.accuracyM, 6.5);
      expect(back.mocked, isTrue);
    });
  });

  group('stamps', () {
    final t = DateTime.utc(2026, 12, 8, 8, 33, 22);

    test('India and Philippines offsets', () {
      expect(
        formatStamp(t, const Duration(hours: 5, minutes: 30)),
        '08 Dec 2026 14:03:22 +05:30',
      );
      expect(
        formatStamp(t, const Duration(hours: 8)),
        '08 Dec 2026 16:33:22 +08:00',
      );
    });

    test('offset crossing midnight changes the date', () {
      expect(
        compactDate(DateTime.utc(2026, 12, 31, 20), const Duration(hours: 8)),
        '20270101',
      );
      expect(formatOffset(const Duration(hours: -3)), '-03:00');
    });

    test('PDF date and spans', () {
      expect(pdfDate(t), 'D:20261208083322Z');
      expect(formatSpan(const Duration(minutes: 14)), '14m');
      expect(formatSpan(const Duration(minutes: 125)), '2h 05m');
    });
  });
}
