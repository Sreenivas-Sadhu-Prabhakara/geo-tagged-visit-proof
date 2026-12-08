import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../domain/jpeg.dart';
import '../domain/proof_check.dart';
import '../domain/service_report.dart';
import '../domain/visit.dart';
import '../domain/visit_book.dart';
import 'field_capture.dart';
import 'report_sharer.dart';
import 'visit_repository.dart';

/// Holds the book the app is showing and writes each change to the phone.
/// All rules live in the domain; this class decides when to save, where ids
/// and clocks come from, and talks to the camera, GPS and share sheet.
class VisitStore extends ChangeNotifier {
  VisitStore({
    required this.repository,
    required this.capture,
    required this.sharer,
    DateTime Function()? clock,
    this._book = VisitBook.empty,
  }) : _clock = clock ?? DateTime.now;

  final VisitRepository repository;
  final FieldCapture capture;
  final ReportSharer sharer;
  final DateTime Function() _clock;

  VisitBook _book;
  VisitBook get book => _book;

  /// Set when the last write failed, so the screen can say so rather than
  /// pretend the evidence is safe.
  String? saveError;

  int _seq = 0;
  String _newId(String prefix) {
    _seq++;
    return '$prefix${_clock().microsecondsSinceEpoch.toRadixString(36)}$_seq';
  }

  DateTime now() => _clock().toUtc();
  Duration get offset => _clock().timeZoneOffset;

  /// Saves run one after another, so two quick edits can never interleave
  /// their writes; each save writes the newest book.
  Future<void> _saving = Future.value();

  Future<void> _commit(VisitBook next) {
    _book = next;
    notifyListeners();
    return _saving = _saving.then((_) async {
      try {
        await repository.save(_book);
        saveError = null;
      } on Exception catch (e) {
        saveError = 'Could not save on this phone: $e';
      }
      notifyListeners();
    });
  }

  Future<Visit> openVisit({
    required String customerName,
    String customerPhone = '',
    String siteAddress = '',
    double? siteLat,
    double? siteLng,
    String equipment = '',
    VisitType visitType = VisitType.amc,
    String complaint = '',
  }) async {
    final (next, visit) = _book.open(
      id: _newId('v'),
      now: _clock(),
      offset: offset,
      customerName: customerName,
      customerPhone: customerPhone,
      siteAddress: siteAddress,
      siteLat: siteLat,
      siteLng: siteLng,
      equipment: equipment,
      visitType: visitType,
      complaint: complaint,
    );
    await _commit(next);
    return visit;
  }

  Future<void> edit(String id, Visit Function(Visit) change) =>
      _commit(_book.edit(id, change));

  /// Takes a GPS fix and records it as the check-in. Returns the problem
  /// text when there is no fix.
  Future<String?> checkIn(String id) async {
    final r = await capture.locate();
    if (r.fix == null) return r.problem;
    await edit(id, (v) => v.copyWith(checkIn: r.fix));
    return null;
  }

  /// Opens the camera, then fixes the location, hashes the exact bytes and
  /// files the photo. A photo with no location is still kept — and flagged.
  /// Returns a message for the technician, or null when all went well.
  Future<String?> addPhoto(String id, PhotoStage stage) async {
    final bytes = await capture.takePhoto();
    if (bytes == null) return 'No photo taken.';
    final takenAt = now();
    if (readJpegInfo(bytes) == null) {
      return 'The camera did not return a JPEG; photo not kept.';
    }
    final r = await capture.locate();
    final photoId = _newId('p');
    final fileName = '$photoId.jpg';
    await repository.writePhoto(fileName, bytes);
    final photo = PhotoEvidence(
      id: photoId,
      stage: stage,
      fileName: fileName,
      sha256: sha256.convert(bytes).toString(),
      byteLength: bytes.length,
      capturedAt: takenAt,
      fix: r.fix,
    );
    await _commit(_book.addPhoto(id, photo));
    return r.fix == null ? 'Photo kept without location: ${r.problem}' : null;
  }

  Future<void> setCaption(String id, String photoId, String caption) => edit(
    id,
    (v) => v.copyWith(
      photos: [
        for (final p in v.photos)
          p.id == photoId
              ? PhotoEvidence(
                  id: p.id,
                  stage: p.stage,
                  fileName: p.fileName,
                  sha256: p.sha256,
                  byteLength: p.byteLength,
                  capturedAt: p.capturedAt,
                  fix: p.fix,
                  caption: caption.trim(),
                )
              : p,
      ],
    ),
  );

  Future<void> removePhoto(String id, String photoId) async {
    final v = _book.byId(id);
    final photo = v?.photos.where((p) => p.id == photoId).firstOrNull;
    if (photo == null) return;
    await _commit(_book.removePhoto(id, photoId));
    await repository.deletePhoto(photo.fileName);
  }

  /// Stores the customer's signature with the time and, if it can be had
  /// quickly, the place.
  Future<void> sign(
    String id, {
    required List<List<SigPoint>> strokes,
    required double aspect,
    required String signerName,
  }) async {
    final signedAt = now();
    final r = await capture.locate();
    await edit(
      id,
      (v) => v.copyWith(
        signature: Signature(
          strokes: strokes,
          aspect: aspect,
          signerName: signerName.trim(),
          signedAt: signedAt,
          fix: r.fix,
        ),
      ),
    );
  }

  Future<void> clearSignature(String id) =>
      edit(id, (v) => v.copyWith(clearSignature: true));

  List<Finding> findings(Visit v) => checkVisit(v, _book.settings.rules);

  /// Seals the visit. Throws [CompletionRefused] if anything is missing.
  Future<void> complete(String id) => _commit(_book.complete(id, now()));

  /// Builds the PDF and the record file, writes both, and returns the paths.
  Future<List<String>> writeReport(Visit v) async {
    final photos = <String, Uint8List>{};
    for (final p in v.photos) {
      final b = await repository.readPhoto(p.fileName);
      if (b != null) photos[p.fileName] = b;
    }
    final pdf = buildServiceReport(
      visit: v,
      photoBytes: photos,
      offset: offset,
      rules: _book.settings.rules,
      generatedAt: now(),
    );
    return [
      await repository.writeOutgoing(reportFileName(v, 'pdf'), pdf),
      await repository.writeOutgoing(
        reportFileName(v, 'json'),
        utf8.encode(buildRecordJson(v)),
      ),
    ];
  }

  /// Opens the share sheet with the report; records the hand-off when the
  /// platform confirms it. Returns whether it was confirmed.
  Future<bool> shareReport(String id) async {
    final v = _book.byId(id);
    if (v == null || !v.isSealed) return false;
    final paths = await writeReport(v);
    final ok = await sharer.share(
      paths: paths,
      text: shareMessage(v, offset),
      subject: 'Service report ${v.reportNo}',
    );
    if (ok) await markHandedOff(id);
    return ok;
  }

  /// For when the share sheet cannot say whether it went through.
  Future<void> markHandedOff(String id) =>
      _commit(_book.recordHandoff(id, now()));

  Future<void> deleteVisit(String id) async {
    final v = _book.byId(id);
    if (v == null) return;
    await _commit(_book.remove(id));
    for (final p in v.photos) {
      await repository.deletePhoto(p.fileName);
    }
  }

  Future<void> updateSettings(Settings s) =>
      _commit(_book.copyWith(settings: s));
}
