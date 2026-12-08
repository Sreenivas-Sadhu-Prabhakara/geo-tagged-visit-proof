import 'geo.dart';
import 'stamps.dart';
import 'visit.dart';

/// Thresholds the office can tune. Defaults suit a technician visiting a
/// house or a shop in a city; a farm pump or a telecom tower may want more.
class ProofRules {
  const ProofRules({
    this.siteRadiusM = 150,
    this.maxAccuracyM = 50,
    this.maxFixAge = const Duration(minutes: 10),
    this.minInkLength = 0.6,
  });

  /// A photo further than this from the site is flagged.
  final int siteRadiusM;

  /// A fix with a worse (larger) accuracy radius than this is flagged.
  final int maxAccuracyM;

  /// A fix taken this long before or after its photo is flagged as stale.
  final Duration maxFixAge;

  /// Minimum signature length in pad-widths. 0.6 is about two short letters;
  /// a dot or a single dash is well under it.
  final double minInkLength;

  Map<String, Object?> toJson() => {
    'siteRadiusM': siteRadiusM,
    'maxAccuracyM': maxAccuracyM,
    'maxFixAgeMin': maxFixAge.inMinutes,
  };

  static ProofRules fromJson(Map<String, Object?>? json) {
    if (json == null) return const ProofRules();
    int clamp(Object? v, int lo, int hi, int dflt) {
      final n = (v as num?)?.toInt() ?? dflt;
      return n < lo ? lo : (n > hi ? hi : n);
    }

    return ProofRules(
      siteRadiusM: clamp(json['siteRadiusM'], 10, 100000, 150),
      maxAccuracyM: clamp(json['maxAccuracyM'], 5, 5000, 50),
      maxFixAge: Duration(minutes: clamp(json['maxFixAgeMin'], 1, 240, 10)),
    );
  }
}

/// A blocker stops the visit being completed; a warning is printed on the
/// report for whoever reads it to weigh.
enum Severity { blocker, warning }

class Finding {
  const Finding(this.code, this.severity, this.message);
  final String code;
  final Severity severity;
  final String message;

  @override
  String toString() => '${severity.name}:$code';
}

/// The point the visit is measured against: the site's own coordinates when
/// the office supplied them, otherwise where the technician checked in,
/// otherwise the first located "before" photo.
({double lat, double lng, String source})? siteReference(Visit v) {
  if (v.hasExplicitSite) {
    return (lat: v.siteLat!, lng: v.siteLng!, source: 'site coordinates');
  }
  if (v.checkIn != null && v.checkIn!.isValid) {
    return (lat: v.checkIn!.lat, lng: v.checkIn!.lng, source: 'check-in');
  }
  for (final p in v.photosOf(PhotoStage.before)) {
    if (p.fix != null && p.fix!.isValid) {
      return (lat: p.fix!.lat, lng: p.fix!.lng, source: 'first before photo');
    }
  }
  return null;
}

/// Metres from the site reference, or null when either point is unknown.
double? distanceFromSite(Visit v, GeoFix? fix) {
  final site = siteReference(v);
  if (site == null || fix == null || !fix.isValid) return null;
  return distanceMetres(site.lat, site.lng, fix.lat, fix.lng);
}

/// Every rule the visit is held to, in the order a reader would ask them.
List<Finding> checkVisit(Visit v, ProofRules rules) {
  final out = <Finding>[];
  void block(String code, String msg) =>
      out.add(Finding(code, Severity.blocker, msg));
  void warn(String code, String msg) =>
      out.add(Finding(code, Severity.warning, msg));

  // --- what must be there before the visit can be sealed ---
  if (v.customerName.trim().isEmpty) {
    block('no-customer', 'Customer name is missing.');
  }
  final before = v.photosOf(PhotoStage.before);
  final after = v.photosOf(PhotoStage.after);
  if (before.isEmpty) block('no-before', 'No "before" photo taken.');
  if (after.isEmpty) block('no-after', 'No "after" photo taken.');
  if (v.workDone.trim().isEmpty) {
    block('no-work', 'Work done is not described.');
  }
  final sig = v.signature;
  if (sig == null) {
    block('no-signature', 'Customer has not signed.');
  } else {
    if (sig.inkLength < rules.minInkLength) {
      block('signature-too-short', 'Signature is too short to be a signature.');
    }
    if (sig.signerName.trim().isEmpty) {
      block('no-signer', 'Name of the person signing is missing.');
    }
  }

  // --- location ---
  if (v.checkIn == null) {
    warn('no-check-in', 'Technician did not check in with a location.');
  } else if (v.hasExplicitSite) {
    final d = distanceFromSite(v, v.checkIn);
    if (d != null && d > rules.siteRadiusM) {
      warn(
        'check-in-far',
        'Check-in was ${formatDistance(d)} from the site coordinates '
            '(limit ${rules.siteRadiusM} m).',
      );
    }
  }
  if (v.checkIn != null && v.checkIn!.mocked) {
    warn('check-in-mocked', 'Check-in location came from a mock-location app.');
  }

  for (final (i, p) in _numbered(v.photos)) {
    final label = '${p.stage.label} photo $i';
    final fix = p.fix;
    if (fix == null || !fix.isValid) {
      warn('photo-no-fix', '$label has no location.');
      continue;
    }
    if (fix.mocked) {
      warn('photo-mocked', '$label location came from a mock-location app.');
    }
    final acc = fix.accuracyM;
    if (acc == null) {
      warn('photo-no-accuracy', '$label location has no accuracy figure.');
    } else if (acc > rules.maxAccuracyM) {
      warn(
        'photo-imprecise',
        '$label location is only accurate to ${acc.round()} m '
            '(limit ${rules.maxAccuracyM} m).',
      );
    }
    final age = p.capturedAt.difference(fix.at).abs();
    if (age > rules.maxFixAge) {
      warn(
        'photo-stale-fix',
        '$label location was taken ${formatSpan(age)} away from the photo.',
      );
    }
    final d = distanceFromSite(v, fix);
    if (d != null && d > rules.siteRadiusM) {
      warn(
        'photo-far',
        '$label was taken ${formatDistance(d)} from the site '
            '(limit ${rules.siteRadiusM} m).',
      );
    }
  }

  // --- order of events ---
  if (before.isNotEmpty && after.isNotEmpty) {
    final lastBefore = before
        .map((p) => p.capturedAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final firstAfter = after
        .map((p) => p.capturedAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    if (firstAfter.isBefore(lastBefore)) {
      warn(
        'after-before-order',
        'An "after" photo is time-stamped earlier than a "before" photo.',
      );
    }
  }
  if (sig != null && after.isNotEmpty) {
    final lastAfter = after
        .map((p) => p.capturedAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    if (sig.signedAt.isBefore(lastAfter)) {
      warn(
        'signed-before-work',
        'Customer signed before the last "after" photo was taken.',
      );
    }
  }
  if (v.checkIn != null && v.photos.isNotEmpty) {
    final first = v.photos
        .map((p) => p.capturedAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    if (first.isBefore(v.checkIn!.at)) {
      warn('photo-before-check-in', 'A photo was taken before check-in.');
    }
  }

  return out;
}

bool canComplete(List<Finding> findings) =>
    !findings.any((f) => f.severity == Severity.blocker);

/// Photos numbered within their own stage: Before 1, Before 2, After 1.
Iterable<(int, PhotoEvidence)> _numbered(List<PhotoEvidence> photos) sync* {
  final counts = <PhotoStage, int>{};
  for (final p in photos) {
    final n = (counts[p.stage] ?? 0) + 1;
    counts[p.stage] = n;
    yield (n, p);
  }
}

/// The same numbering, for the report and the screens.
Map<String, int> photoNumbers(List<PhotoEvidence> photos) => {
  for (final (n, p) in _numbered(photos)) p.id: n,
};
