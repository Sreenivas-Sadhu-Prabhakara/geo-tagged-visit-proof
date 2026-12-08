import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'proof_check.dart';
import 'stamps.dart';
import 'visit.dart';

/// Who is using the phone and how their reports are numbered and judged.
class Settings {
  const Settings({
    this.firmName = '',
    this.technician = '',
    this.reportPrefix = 'SR',
    this.rules = const ProofRules(),
  });

  final String firmName;
  final String technician;
  final String reportPrefix;
  final ProofRules rules;

  Settings copyWith({
    String? firmName,
    String? technician,
    String? reportPrefix,
    ProofRules? rules,
  }) => Settings(
    firmName: firmName ?? this.firmName,
    technician: technician ?? this.technician,
    reportPrefix: reportPrefix ?? this.reportPrefix,
    rules: rules ?? this.rules,
  );

  Map<String, Object?> toJson() => {
    'firmName': firmName,
    'technician': technician,
    'reportPrefix': reportPrefix,
    'rules': rules.toJson(),
  };

  static Settings fromJson(Map<String, Object?>? json) {
    if (json == null) return const Settings();
    return Settings(
      firmName: json['firmName'] as String? ?? '',
      technician: json['technician'] as String? ?? '',
      reportPrefix: sanitizePrefix(json['reportPrefix'] as String? ?? 'SR'),
      rules: ProofRules.fromJson(
        (json['rules'] as Map?)?.cast<String, Object?>(),
      ),
    );
  }
}

/// Letters and digits only, at most 6, upper case; empty falls back to SR.
String sanitizePrefix(String raw) {
  final clean = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (clean.isEmpty) return 'SR';
  return clean.length > 6 ? clean.substring(0, 6) : clean;
}

/// `SR-20261208-0007`: prefix, the local date the visit was opened, and a
/// running number that never repeats on this phone.
String reportNumber(String prefix, DateTime utc, Duration offset, int seq) =>
    '${sanitizePrefix(prefix)}-${compactDate(utc, offset)}-'
    '${seq.toString().padLeft(4, '0')}';

/// SHA-256 over the visit's evidence fields, in a fixed key order. Printed on
/// every page of the report; recomputing it from the stored visit shows
/// whether anything was changed after sealing.
String evidenceDigest(Visit v) =>
    sha256.convert(utf8.encode(jsonEncode(v.evidenceJson()))).toString();

bool digestMatches(Visit v) =>
    v.evidenceDigest != null && v.evidenceDigest == evidenceDigest(v);

/// Why a completion was refused.
class CompletionRefused implements Exception {
  const CompletionRefused(this.blockers);
  final List<Finding> blockers;

  @override
  String toString() =>
      'Cannot complete: ${blockers.map((f) => f.message).join(' ')}';
}

/// Every visit on this phone plus the settings. Immutable: each operation
/// returns the next book, which the data layer writes to disk.
class VisitBook {
  const VisitBook({
    this.settings = const Settings(),
    this.nextSeq = 1,
    this.visits = const [],
  });

  static const empty = VisitBook();
  static const formatVersion = 1;

  final Settings settings;
  final int nextSeq;
  final List<Visit> visits;

  Visit? byId(String id) {
    for (final v in visits) {
      if (v.id == id) return v;
    }
    return null;
  }

  /// Open visits first, then the outbox, then those handed off; newest first
  /// inside each group.
  List<Visit> get ordered {
    final list = [...visits];
    list.sort((a, b) {
      final s = a.status.index.compareTo(b.status.index);
      if (s != 0) return s;
      return b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  /// Completed visits whose report has not yet left the phone.
  List<Visit> get outbox =>
      ordered.where((v) => v.status == VisitStatus.awaitingHandoff).toList();

  VisitBook copyWith({Settings? settings, int? nextSeq, List<Visit>? visits}) =>
      VisitBook(
        settings: settings ?? this.settings,
        nextSeq: nextSeq ?? this.nextSeq,
        visits: visits ?? this.visits,
      );

  /// Opens a new visit, stamped with the current firm and technician.
  (VisitBook, Visit) open({
    required String id,
    required DateTime now,
    required Duration offset,
    required String customerName,
    String customerPhone = '',
    String siteAddress = '',
    double? siteLat,
    double? siteLng,
    String equipment = '',
    VisitType visitType = VisitType.amc,
    String complaint = '',
  }) {
    final visit = Visit(
      id: id,
      reportNo: reportNumber(settings.reportPrefix, now, offset, nextSeq),
      createdAt: now.toUtc(),
      customerName: customerName.trim(),
      customerPhone: customerPhone.trim(),
      siteAddress: siteAddress.trim(),
      siteLat: siteLat,
      siteLng: siteLng,
      equipment: equipment.trim(),
      visitType: visitType,
      complaint: complaint.trim(),
      technician: settings.technician,
      firmName: settings.firmName,
    );
    return (copyWith(nextSeq: nextSeq + 1, visits: [...visits, visit]), visit);
  }

  /// Applies [change] to an open visit. A sealed visit refuses every change.
  VisitBook edit(String id, Visit Function(Visit) change) {
    final v = byId(id);
    if (v == null) return this;
    if (v.isSealed) throw SealedVisitError(v.reportNo);
    return _replace(change(v));
  }

  VisitBook addPhoto(String id, PhotoEvidence photo) =>
      edit(id, (v) => v.copyWith(photos: [...v.photos, photo]));

  VisitBook removePhoto(String id, String photoId) => edit(
    id,
    (v) => v.copyWith(photos: v.photos.where((p) => p.id != photoId).toList()),
  );

  /// Seals the visit if no blocker remains; throws [CompletionRefused]
  /// otherwise. The digest is computed over the sealed state, including the
  /// completion time.
  VisitBook complete(String id, DateTime now) {
    final v = byId(id);
    if (v == null) return this;
    if (v.isSealed) throw SealedVisitError(v.reportNo);
    final blockers = checkVisit(
      v,
      settings.rules,
    ).where((f) => f.severity == Severity.blocker).toList();
    if (blockers.isNotEmpty) throw CompletionRefused(blockers);
    final sealed = v.copyWith(completedAt: now.toUtc());
    return _replace(sealed.copyWith(evidenceDigest: evidenceDigest(sealed)));
  }

  /// Records that the report left the phone through the share sheet.
  VisitBook recordHandoff(String id, DateTime now) {
    final v = byId(id);
    if (v == null || !v.isSealed) return this;
    return _replace(v.copyWith(handoffs: [...v.handoffs, now.toUtc()]));
  }

  VisitBook remove(String id) =>
      copyWith(visits: visits.where((v) => v.id != id).toList());

  VisitBook _replace(Visit next) =>
      copyWith(visits: [for (final v in visits) v.id == next.id ? next : v]);

  Map<String, Object?> toJson() => {
    'format': 'visit-proof',
    'version': formatVersion,
    'settings': settings.toJson(),
    'nextSeq': nextSeq,
    'visits': [for (final v in visits) v.toJson()],
  };

  static VisitBook fromJson(Map<String, Object?> json) {
    if (json['format'] != 'visit-proof') {
      throw const FormatException('Not a Visit Proof book.');
    }
    final version = (json['version'] as num?)?.toInt() ?? 0;
    if (version > formatVersion) {
      throw FormatException('Book is format v$version; this app reads v1.');
    }
    final visits = [
      for (final v in json['visits'] as List? ?? const [])
        Visit.fromJson((v as Map).cast<String, Object?>()),
    ];
    // Never reuse a report number, even if the stored counter was lost.
    final stored = (json['nextSeq'] as num?)?.toInt() ?? 1;
    final seq = stored > visits.length ? stored : visits.length + 1;
    return VisitBook(
      settings: Settings.fromJson(
        (json['settings'] as Map?)?.cast<String, Object?>(),
      ),
      nextSeq: seq,
      visits: visits,
    );
  }
}
