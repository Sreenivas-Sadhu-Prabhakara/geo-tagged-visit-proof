import 'dart:math' as math;

/// One reading from the phone's location service, frozen at the moment it was
/// taken. Coordinates are WGS84 degrees; accuracy is the horizontal radius in
/// metres that the platform reports (68% confidence on both Android and iOS).
class GeoFix {
  const GeoFix({
    required this.lat,
    required this.lng,
    required this.at,
    this.accuracyM,
    this.mocked = false,
  });

  final double lat;
  final double lng;

  /// When the fix was taken, in UTC.
  final DateTime at;

  /// Null when the platform gave no accuracy figure.
  final double? accuracyM;

  /// True when Android says the position came from a mock-location app.
  final bool mocked;

  bool get isValid => isValidCoordinate(lat, lng);

  Map<String, Object?> toJson() => {
    'lat': lat,
    'lng': lng,
    'at': at.toUtc().toIso8601String(),
    'accuracyM': accuracyM,
    'mocked': mocked,
  };

  static GeoFix fromJson(Map<String, Object?> json) => GeoFix(
    lat: (json['lat'] as num).toDouble(),
    lng: (json['lng'] as num).toDouble(),
    at: DateTime.parse(json['at'] as String).toUtc(),
    accuracyM: (json['accuracyM'] as num?)?.toDouble(),
    mocked: json['mocked'] as bool? ?? false,
  );
}

bool isValidCoordinate(double lat, double lng) =>
    lat.isFinite &&
    lng.isFinite &&
    lat >= -90 &&
    lat <= 90 &&
    lng >= -180 &&
    lng <= 180 &&
    // 0,0 is in the Gulf of Guinea; for a site in India or the Philippines it
    // only ever means "no fix".
    !(lat == 0 && lng == 0);

/// Mean Earth radius (IUGG), metres.
const double _earthRadiusM = 6371008.8;

/// Great-circle distance between two points in metres (haversine). Over the
/// few hundred metres that matter here the error against the WGS84 ellipsoid
/// is well under a metre, far below any phone's GPS accuracy.
double distanceMetres(double lat1, double lng1, double lat2, double lng2) {
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLng = rad(lng2 - lng1);
  final a =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(lat1)) *
          math.cos(rad(lat2)) *
          math.pow(math.sin(dLng / 2), 2);
  return 2 * _earthRadiusM * math.asin(math.min(1, math.sqrt(a)));
}

double fixDistance(GeoFix a, GeoFix b) =>
    distanceMetres(a.lat, a.lng, b.lat, b.lng);

/// `12.971600, 77.594600` — six decimals is about 11 cm, more than a phone
/// can honestly claim, and the same form Google Maps accepts when pasted.
String formatLatLng(double lat, double lng) =>
    '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}';

/// `23 m` under a kilometre, `1.4 km` above.
String formatDistance(double metres) {
  if (metres < 1000) return '${metres.round()} m';
  return '${(metres / 1000).toStringAsFixed(1)} km';
}

/// Parses "12.9716, 77.5946" (comma or space separated) as typed or pasted
/// from a maps app. Returns null for anything that is not a valid point.
({double lat, double lng})? parseLatLng(String input) {
  final parts = input
      .trim()
      .split(RegExp(r'[,\s]+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.length != 2) return null;
  final lat = double.tryParse(parts[0]);
  final lng = double.tryParse(parts[1]);
  if (lat == null || lng == null || !isValidCoordinate(lat, lng)) return null;
  return (lat: lat, lng: lng);
}
