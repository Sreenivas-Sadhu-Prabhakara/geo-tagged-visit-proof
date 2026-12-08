import 'dart:math' as math;

import 'geo.dart';

enum VisitType {
  amc('AMC visit'),
  warranty('Warranty repair'),
  paid('Paid service call'),
  installation('Installation'),
  other('Other');

  const VisitType(this.label);
  final String label;

  static VisitType byName(String? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => other);
}

enum PhotoStage {
  before('Before'),
  after('After');

  const PhotoStage(this.label);
  final String label;
}

/// One photo and everything that makes it evidence: when, where, and a
/// SHA-256 of the exact bytes so a later copy can be checked against it.
class PhotoEvidence {
  const PhotoEvidence({
    required this.id,
    required this.stage,
    required this.fileName,
    required this.sha256,
    required this.byteLength,
    required this.capturedAt,
    this.fix,
    this.caption = '',
  });

  final String id;
  final PhotoStage stage;

  /// Name of the JPEG inside the app's own photo folder.
  final String fileName;
  final String sha256;
  final int byteLength;

  /// UTC, taken from the phone clock the moment the camera returned.
  final DateTime capturedAt;

  /// Null when no location could be had; the report says so plainly.
  final GeoFix? fix;
  final String caption;

  Map<String, Object?> toJson() => {
    'id': id,
    'stage': stage.name,
    'fileName': fileName,
    'sha256': sha256,
    'byteLength': byteLength,
    'capturedAt': capturedAt.toUtc().toIso8601String(),
    'fix': fix?.toJson(),
    'caption': caption,
  };

  static PhotoEvidence fromJson(Map<String, Object?> json) => PhotoEvidence(
    id: json['id'] as String,
    stage: json['stage'] == 'after' ? PhotoStage.after : PhotoStage.before,
    fileName: json['fileName'] as String,
    sha256: json['sha256'] as String,
    byteLength: (json['byteLength'] as num).toInt(),
    capturedAt: DateTime.parse(json['capturedAt'] as String).toUtc(),
    fix: json['fix'] == null
        ? null
        : GeoFix.fromJson((json['fix'] as Map).cast<String, Object?>()),
    caption: json['caption'] as String? ?? '',
  );
}

/// A point on the signature pad, normalised to 0..1 in both axes so the
/// signature can be redrawn at any size — on screen or as vectors in the PDF.
typedef SigPoint = ({double x, double y});

class Signature {
  const Signature({
    required this.strokes,
    required this.aspect,
    required this.signerName,
    required this.signedAt,
    this.fix,
  });

  /// Each stroke is one finger-down to finger-up.
  final List<List<SigPoint>> strokes;

  /// Width over height of the pad it was drawn on.
  final double aspect;
  final String signerName;
  final DateTime signedAt;
  final GeoFix? fix;

  /// Total drawn length in pad-widths. A tap or a short dash is not a
  /// signature; the proof check uses this to refuse one.
  double get inkLength {
    var total = 0.0;
    for (final stroke in strokes) {
      for (var i = 1; i < stroke.length; i++) {
        final dx = stroke[i].x - stroke[i - 1].x;
        final dy = (stroke[i].y - stroke[i - 1].y) / aspect;
        total += math.sqrt(dx * dx + dy * dy);
      }
    }
    return total;
  }

  Map<String, Object?> toJson() => {
    'strokes': [
      for (final s in strokes)
        [
          for (final p in s) [_round4(p.x), _round4(p.y)],
        ],
    ],
    'aspect': aspect,
    'signerName': signerName,
    'signedAt': signedAt.toUtc().toIso8601String(),
    'fix': fix?.toJson(),
  };

  static Signature fromJson(Map<String, Object?> json) => Signature(
    strokes: [
      for (final s in json['strokes'] as List)
        [
          for (final p in s as List)
            (
              x: ((p as List)[0] as num).toDouble(),
              y: (p[1] as num).toDouble(),
            ),
        ],
    ],
    aspect: (json['aspect'] as num).toDouble(),
    signerName: json['signerName'] as String,
    signedAt: DateTime.parse(json['signedAt'] as String).toUtc(),
    fix: json['fix'] == null
        ? null
        : GeoFix.fromJson((json['fix'] as Map).cast<String, Object?>()),
  );
}

/// Four decimals of a pad width is under a tenth of a pixel on any phone.
double _round4(double v) => (v * 10000).round() / 10000;

enum VisitStatus { open, awaitingHandoff, handedOff }

/// One service visit. Immutable; every change returns a new [Visit].
///
/// Once [completedAt] is set the evidence is sealed: the photos, notes and
/// signature cannot change, and [evidenceDigest] fingerprints them.
class Visit {
  const Visit({
    required this.id,
    required this.reportNo,
    required this.createdAt,
    required this.customerName,
    this.customerPhone = '',
    this.siteAddress = '',
    this.siteLat,
    this.siteLng,
    this.equipment = '',
    this.visitType = VisitType.amc,
    this.complaint = '',
    this.workDone = '',
    this.technician = '',
    this.firmName = '',
    this.checkIn,
    this.photos = const [],
    this.signature,
    this.completedAt,
    this.evidenceDigest,
    this.handoffs = const [],
  });

  final String id;
  final String reportNo;
  final DateTime createdAt;
  final String customerName;
  final String customerPhone;
  final String siteAddress;

  /// The site's own coordinates, if the office gave them. When absent the
  /// check-in fix stands in as the site.
  final double? siteLat;
  final double? siteLng;

  /// Make, model, serial — whatever identifies the unit serviced.
  final String equipment;
  final VisitType visitType;
  final String complaint;
  final String workDone;
  final String technician;
  final String firmName;
  final GeoFix? checkIn;
  final List<PhotoEvidence> photos;
  final Signature? signature;
  final DateTime? completedAt;
  final String? evidenceDigest;

  /// Every time the report was handed to the share sheet and the platform
  /// reported success. The outbox is completed visits with none of these.
  final List<DateTime> handoffs;

  bool get isSealed => completedAt != null;

  VisitStatus get status {
    if (!isSealed) return VisitStatus.open;
    if (handoffs.isEmpty) return VisitStatus.awaitingHandoff;
    return VisitStatus.handedOff;
  }

  List<PhotoEvidence> photosOf(PhotoStage stage) =>
      photos.where((p) => p.stage == stage).toList();

  bool get hasExplicitSite =>
      siteLat != null &&
      siteLng != null &&
      isValidCoordinate(siteLat!, siteLng!);

  Visit copyWith({
    String? customerName,
    String? customerPhone,
    String? siteAddress,
    double? siteLat,
    double? siteLng,
    bool clearSite = false,
    String? equipment,
    VisitType? visitType,
    String? complaint,
    String? workDone,
    String? technician,
    String? firmName,
    GeoFix? checkIn,
    List<PhotoEvidence>? photos,
    Signature? signature,
    bool clearSignature = false,
    DateTime? completedAt,
    String? evidenceDigest,
    List<DateTime>? handoffs,
  }) => Visit(
    id: id,
    reportNo: reportNo,
    createdAt: createdAt,
    customerName: customerName ?? this.customerName,
    customerPhone: customerPhone ?? this.customerPhone,
    siteAddress: siteAddress ?? this.siteAddress,
    siteLat: clearSite ? null : (siteLat ?? this.siteLat),
    siteLng: clearSite ? null : (siteLng ?? this.siteLng),
    equipment: equipment ?? this.equipment,
    visitType: visitType ?? this.visitType,
    complaint: complaint ?? this.complaint,
    workDone: workDone ?? this.workDone,
    technician: technician ?? this.technician,
    firmName: firmName ?? this.firmName,
    checkIn: checkIn ?? this.checkIn,
    photos: photos ?? this.photos,
    signature: clearSignature ? null : (signature ?? this.signature),
    completedAt: completedAt ?? this.completedAt,
    evidenceDigest: evidenceDigest ?? this.evidenceDigest,
    handoffs: handoffs ?? this.handoffs,
  );

  /// The evidence fields only — what [evidenceDigest] covers. Handoffs are
  /// left out because they happen after sealing.
  Map<String, Object?> evidenceJson() => {
    'id': id,
    'reportNo': reportNo,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'customerName': customerName,
    'customerPhone': customerPhone,
    'siteAddress': siteAddress,
    'siteLat': siteLat,
    'siteLng': siteLng,
    'equipment': equipment,
    'visitType': visitType.name,
    'complaint': complaint,
    'workDone': workDone,
    'technician': technician,
    'firmName': firmName,
    'checkIn': checkIn?.toJson(),
    'photos': [for (final p in photos) p.toJson()],
    'signature': signature?.toJson(),
    'completedAt': completedAt?.toUtc().toIso8601String(),
  };

  Map<String, Object?> toJson() => {
    ...evidenceJson(),
    'evidenceDigest': evidenceDigest,
    'handoffs': [for (final h in handoffs) h.toUtc().toIso8601String()],
  };

  static Visit fromJson(Map<String, Object?> json) {
    DateTime? time(Object? v) =>
        v == null ? null : DateTime.parse(v as String).toUtc();
    Map<String, Object?>? map(Object? v) =>
        v == null ? null : (v as Map).cast<String, Object?>();
    return Visit(
      id: json['id'] as String,
      reportNo: json['reportNo'] as String,
      createdAt: time(json['createdAt'])!,
      customerName: json['customerName'] as String? ?? '',
      customerPhone: json['customerPhone'] as String? ?? '',
      siteAddress: json['siteAddress'] as String? ?? '',
      siteLat: (json['siteLat'] as num?)?.toDouble(),
      siteLng: (json['siteLng'] as num?)?.toDouble(),
      equipment: json['equipment'] as String? ?? '',
      visitType: VisitType.byName(json['visitType'] as String?),
      complaint: json['complaint'] as String? ?? '',
      workDone: json['workDone'] as String? ?? '',
      technician: json['technician'] as String? ?? '',
      firmName: json['firmName'] as String? ?? '',
      checkIn: map(json['checkIn']) == null
          ? null
          : GeoFix.fromJson(map(json['checkIn'])!),
      photos: [
        for (final p in json['photos'] as List? ?? const [])
          PhotoEvidence.fromJson((p as Map).cast<String, Object?>()),
      ],
      signature: map(json['signature']) == null
          ? null
          : Signature.fromJson(map(json['signature'])!),
      completedAt: time(json['completedAt']),
      evidenceDigest: json['evidenceDigest'] as String?,
      handoffs: [
        for (final h in json['handoffs'] as List? ?? const [])
          DateTime.parse(h as String).toUtc(),
      ],
    );
  }
}

/// Thrown when a change would alter a sealed visit.
class SealedVisitError implements Exception {
  const SealedVisitError(this.reportNo);
  final String reportNo;

  @override
  String toString() =>
      'Visit $reportNo is completed and sealed; its evidence cannot change.';
}
