import 'dart:typed_data';

/// What the PDF writer needs to embed a JPEG as-is: its pixel size, colour
/// components, and the EXIF orientation the camera wrote.
class JpegInfo {
  const JpegInfo({
    required this.width,
    required this.height,
    required this.components,
    this.orientation = 1,
  });

  final int width;
  final int height;

  /// 1 = grey, 3 = YCbCr/RGB, 4 = CMYK.
  final int components;

  /// EXIF orientation 1..8; 1 when absent.
  final int orientation;

  /// True when the picture must be turned a quarter for display, so its
  /// shown width is its stored height.
  bool get isQuarterTurned => orientation >= 5 && orientation <= 8;
  int get displayWidth => isQuarterTurned ? height : width;
  int get displayHeight => isQuarterTurned ? width : height;
}

/// Reads the frame header (SOFn) and the EXIF orientation from a JPEG.
/// Returns null for anything that is not a baseline/progressive JPEG with a
/// readable frame header — the report then shows a placeholder, it does not
/// crash.
JpegInfo? readJpegInfo(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  var orientation = 1;
  var i = 2;
  while (i + 4 <= b.length) {
    if (b[i] != 0xFF) return null;
    final marker = b[i + 1];
    if (marker == 0xFF) {
      i++; // fill byte
      continue;
    }
    if (marker == 0xD8 ||
        (marker >= 0xD0 && marker <= 0xD7) ||
        marker == 0x01) {
      i += 2;
      continue;
    }
    if (marker == 0xD9 || marker == 0xDA) return null; // EOI / SOS before SOF
    final len = (b[i + 2] << 8) | b[i + 3];
    if (len < 2 || i + 2 + len > b.length) return null;
    final seg = i + 4;
    if (marker == 0xE1) {
      orientation = _exifOrientation(b, seg, len - 2) ?? orientation;
    }
    final isSof =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isSof) {
      if (len < 8) return null;
      final height = (b[seg + 1] << 8) | b[seg + 2];
      final width = (b[seg + 3] << 8) | b[seg + 4];
      final comps = b[seg + 5];
      if (width == 0 || height == 0) return null;
      if (comps != 1 && comps != 3 && comps != 4) return null;
      return JpegInfo(
        width: width,
        height: height,
        components: comps,
        orientation: orientation,
      );
    }
    i += 2 + len;
  }
  return null;
}

/// Finds tag 0x0112 in IFD0 of an APP1 "Exif" segment.
int? _exifOrientation(Uint8List b, int start, int length) {
  final end = start + length;
  if (length < 14) return null;
  const exif = [0x45, 0x78, 0x69, 0x66, 0, 0]; // "Exif\0\0"
  for (var k = 0; k < 6; k++) {
    if (b[start + k] != exif[k]) return null;
  }
  final tiff = start + 6;
  final little = b[tiff] == 0x49 && b[tiff + 1] == 0x49; // "II"
  final big = b[tiff] == 0x4D && b[tiff + 1] == 0x4D; // "MM"
  if (!little && !big) return null;
  int u16(int o) => little ? b[o] | (b[o + 1] << 8) : (b[o] << 8) | b[o + 1];
  int u32(int o) => little
      ? b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)
      : (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
  final ifd = tiff + u32(tiff + 4);
  if (ifd + 2 > end) return null;
  final count = u16(ifd);
  for (var n = 0; n < count; n++) {
    final e = ifd + 2 + n * 12;
    if (e + 12 > end) return null;
    if (u16(e) == 0x0112) {
      final v = u16(e + 8);
      return v >= 1 && v <= 8 ? v : null;
    }
  }
  return null;
}
