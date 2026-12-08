import 'dart:async';
import 'dart:typed_data';

import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';

import '../domain/geo.dart';

/// A location attempt: a fix, or the plain reason there is none.
class LocateResult {
  const LocateResult.fix(GeoFix this.fix) : problem = null;
  const LocateResult.failed(String this.problem) : fix = null;

  final GeoFix? fix;
  final String? problem;
}

/// The two things the app needs from the hardware.
abstract class FieldCapture {
  Future<LocateResult> locate();

  /// Opens the camera; null when the technician backs out.
  Future<Uint8List?> takePhoto();
}

/// The real camera and GPS. Works with no network: GPS needs only the sky,
/// and the camera nothing at all.
class DeviceCapture implements FieldCapture {
  final ImagePicker _picker = ImagePicker();

  @override
  Future<LocateResult> locate() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const LocateResult.failed(
          'Location is switched off on this phone.',
        );
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return const LocateResult.failed(
          'Location permission was refused. Photos will carry no location.',
        );
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.best,
          timeLimit: Duration(seconds: 25),
        ),
      );
      return LocateResult.fix(
        GeoFix(
          lat: p.latitude,
          lng: p.longitude,
          at: p.timestamp.toUtc(),
          // Some platforms report 0 when they have no figure.
          accuracyM: p.accuracy > 0 ? p.accuracy : null,
          mocked: p.isMocked,
        ),
      );
    } on TimeoutException {
      return const LocateResult.failed(
        'No GPS fix within 25 seconds. Step outside or near a window.',
      );
    } on Exception catch (e) {
      return LocateResult.failed('Could not get a location: $e');
    }
  }

  @override
  Future<Uint8List?> takePhoto() async {
    // Camera only, never the gallery: a gallery photo could be from any day.
    // A quality below 100 makes the plugin re-encode to JPEG on both
    // platforms (iOS would otherwise keep HEIC, which a PDF cannot hold).
    final shot = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 80,
    );
    return shot?.readAsBytes();
  }
}
