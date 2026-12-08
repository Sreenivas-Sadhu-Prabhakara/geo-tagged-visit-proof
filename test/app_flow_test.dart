import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visit_proof/data/field_capture.dart';
import 'package:visit_proof/data/report_sharer.dart';
import 'package:visit_proof/data/visit_repository.dart';
import 'package:visit_proof/data/visit_store.dart';
import 'package:visit_proof/domain/geo.dart';
import 'package:visit_proof/domain/visit.dart';
import 'package:visit_proof/domain/visit_book.dart';
import 'package:visit_proof/main.dart';

import 'support.dart';

/// Stands in for the camera and GPS: every photo is the fixture JPEG and
/// every fix is on the site, unless told there is no fix.
class FakeCapture implements FieldCapture {
  FakeCapture(this.clock);
  final DateTime Function() clock;
  bool gpsWorks = true;
  int photos = 0;

  @override
  Future<LocateResult> locate() async => gpsWorks
      ? LocateResult.fix(
          GeoFix(lat: siteLat, lng: siteLng, at: clock(), accuracyM: 6),
        )
      : const LocateResult.failed('No GPS fix.');

  @override
  Future<Uint8List?> takePhoto() async {
    photos++;
    return fixture('plain.jpg');
  }
}

class FakeSharer implements ReportSharer {
  List<String>? paths;
  String? text;

  @override
  Future<bool> share({
    required List<String> paths,
    required String text,
    required String subject,
  }) async {
    this.paths = paths;
    this.text = text;
    return true;
  }
}

void main() {
  late MemoryVisitRepository repo;
  late FakeCapture capture;
  late FakeSharer sharer;
  late VisitStore store;

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var tick = 0;
    // UTC clock, one second per call, so the order of events is real.
    DateTime clock() => t0.add(Duration(seconds: tick++));
    repo = MemoryVisitRepository(
      const VisitBook(
        settings: Settings(firmName: 'CoolCare', technician: 'Suresh'),
      ),
    );
    capture = FakeCapture(clock);
    sharer = FakeSharer();
    store = VisitStore(
      repository: repo,
      capture: capture,
      sharer: sharer,
      clock: clock,
      book: repo.book,
    );
    await tester.pumpWidget(VisitProofApp(store: store));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  Future<void> startVisit(WidgetTester tester) async {
    await tap(tester, 'New visit');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Customer name *'),
      'Ramesh Traders',
    );
    await tap(tester, 'Start visit');
  }

  testWidgets('empty phone invites the first visit', (tester) async {
    await pumpApp(tester);
    expect(find.text('No visits yet'), findsOneWidget);
    expect(find.text('New visit'), findsOneWidget);
  });

  testWidgets('a visit needs a customer name', (tester) async {
    await pumpApp(tester);
    await tap(tester, 'New visit');
    await tap(tester, 'Start visit');
    expect(find.text('Customer name is needed'), findsOneWidget);
    expect(repo.book.visits, isEmpty);
  });

  testWidgets('full visit: check in, photos, work, signature, seal, share', (
    tester,
  ) async {
    await pumpApp(tester);
    await startVisit(tester);
    expect(find.text('SR-20261208-0001'), findsOneWidget);

    Finder completeButton() =>
        find.widgetWithText(FilledButton, 'Complete visit');
    expect(tester.widget<FilledButton>(completeButton()).onPressed, isNull);

    await tap(tester, 'Check in here');
    expect(find.textContaining('12.971600, 77.594600'), findsOneWidget);

    await tap(tester, 'Take before photo');
    await tester.enterText(
      find.byKey(const Key('work-done')),
      'Cleaned filters.',
    );
    await tester.pumpAndSettle();
    await tap(tester, 'Take after photo');
    expect(capture.photos, 2);

    await tap(tester, 'Get customer signature');
    expect(
      find.textContaining('I confirm the technician visited'),
      findsOneWidget,
    );
    await tester.drag(
      find.byKey(const Key('signature-pad')),
      const Offset(200, 40),
    );
    await tester.drag(
      find.byKey(const Key('signature-pad')),
      const Offset(-150, 30),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'Save signature');

    final v = repo.book.visits.single;
    expect(v.photosOf(PhotoStage.before), hasLength(1));
    expect(v.photosOf(PhotoStage.after), hasLength(1));
    expect(v.photos.first.fix, isNotNull);
    expect(v.photos.first.sha256, hasLength(64));
    expect(repo.photos.keys, hasLength(2));
    expect(v.workDone, 'Cleaned filters.');
    expect(v.signature!.signerName, 'Ramesh Traders');
    expect(find.text('Everything is in place.'), findsOneWidget);

    await tester.tap(completeButton());
    await tester.pumpAndSettle();
    await tap(tester, 'Complete');
    expect(find.textContaining('Completed 08 Dec 2026'), findsOneWidget);
    expect(find.textContaining('matches.'), findsOneWidget);
    expect(find.text('Take after photo'), findsNothing);
    expect(repo.book.outbox, hasLength(1));

    await tap(tester, 'Share report (PDF)');
    expect(sharer.paths, [
      'memory://SR-20261208-0001_Ramesh-Traders.pdf',
      'memory://SR-20261208-0001_Ramesh-Traders.json',
    ]);
    final pdf = repo.outgoing['SR-20261208-0001_Ramesh-Traders.pdf']!;
    expect(String.fromCharCodes(pdf.take(8)), '%PDF-1.4');
    expect(sharer.text, contains('signed by Ramesh Traders'));
    expect(repo.book.visits.single.status, VisitStatus.handedOff);
    expect(repo.book.outbox, isEmpty);
  });

  testWidgets('a photo with no GPS is kept, flagged and explained', (
    tester,
  ) async {
    await pumpApp(tester);
    await startVisit(tester);
    capture.gpsWorks = false;
    await tap(tester, 'Take before photo');
    expect(find.textContaining('Photo kept without location'), findsOneWidget);
    expect(find.text('Before photo 1 has no location.'), findsOneWidget);
    expect(repo.book.visits.single.photos.single.fix, isNull);
  });

  testWidgets('home lists the unsent report in the outbox', (tester) async {
    await pumpApp(tester);
    await startVisit(tester);
    final id = repo.book.visits.single.id;
    await store.checkIn(id);
    await store.addPhoto(id, PhotoStage.before);
    await store.addPhoto(id, PhotoStage.after);
    await store.edit(id, (v) => v.copyWith(workDone: 'Done'));
    await store.sign(
      id,
      strokes: signature().strokes,
      aspect: 3,
      signerName: 'R',
    );
    await store.complete(id);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Completed - waiting to send'), findsOneWidget);
    expect(find.textContaining('1 report waiting to be sent'), findsOneWidget);
  });
}
