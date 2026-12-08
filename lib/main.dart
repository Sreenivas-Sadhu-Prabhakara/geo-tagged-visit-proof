import 'package:flutter/material.dart';

import 'data/field_capture.dart';
import 'data/report_sharer.dart';
import 'data/visit_repository.dart';
import 'data/visit_store.dart';
import 'domain/visit_book.dart';
import 'ui/app_scope.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  VisitRepository repository;
  VisitBook book;
  String? startupProblem;
  try {
    repository = await FileVisitRepository.open();
    book = await repository.load();
  } on Exception catch (e) {
    // The app still opens so the technician sees why, but nothing it records
    // will outlive the session — the banner on the home screen says so.
    repository = MemoryVisitRepository();
    book = VisitBook.empty;
    startupProblem = 'Visits cannot be stored on this phone ($e).';
  }

  final store = VisitStore(
    repository: repository,
    capture: DeviceCapture(),
    sharer: SystemReportSharer(),
    book: book,
  )..saveError = startupProblem;
  runApp(VisitProofApp(store: store));
}

class VisitProofApp extends StatelessWidget {
  const VisitProofApp({required this.store, super.key});

  final VisitStore store;

  @override
  Widget build(BuildContext context) {
    return VisitScope(
      notifier: store,
      child: MaterialApp(
        title: 'Visit Proof',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        home: const HomeScreen(),
      ),
    );
  }
}
