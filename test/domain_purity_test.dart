import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `lib/domain/` is the whole of the evidence logic and must run without a
/// device, so this fails the build if a Flutter or plugin import creeps in.
void main() {
  final domain = Directory('lib/domain');

  test('no file in lib/domain imports Flutter or a platform plugin', () {
    const banned = <String>[
      'package:flutter/',
      'dart:ui',
      'dart:io',
      'package:geolocator/',
      'package:image_picker/',
      'package:path_provider/',
      'package:share_plus/',
    ];
    final offences = <String>[];
    for (final file in domain.listSync().whereType<File>()) {
      for (final line in file.readAsLinesSync()) {
        final t = line.trim();
        if (!t.startsWith('import ') && !t.startsWith('export ')) continue;
        for (final b in banned) {
          if (t.contains(b)) offences.add('${file.path}: $t');
        }
      }
    }
    expect(offences, isEmpty);
  });

  test('nothing in lib opens a network connection', () {
    // "Sync" is the share sheet; the app itself never connects anywhere.
    const banned = <String>[
      'package:http/',
      'dart:html',
      'HttpClient',
      'Socket.connect',
      'WebSocket',
    ];
    final offences = <String>[];
    for (final e in Directory('lib').listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final src = e.readAsStringSync();
      for (final b in banned) {
        if (src.contains(b)) offences.add('${e.path}: $b');
      }
    }
    expect(offences, isEmpty);
  });

  test('the release Android manifest asks for no internet permission', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, isNot(contains('android.permission.INTERNET')));
    expect(manifest, contains('android.permission.ACCESS_FINE_LOCATION'));
  });
}
