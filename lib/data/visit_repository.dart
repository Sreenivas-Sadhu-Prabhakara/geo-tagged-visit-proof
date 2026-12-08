import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../domain/visit_book.dart';

/// Where the book, the photos and the generated reports live.
abstract class VisitRepository {
  Future<VisitBook> load();
  Future<void> save(VisitBook book);

  /// Stores a photo's bytes under [fileName]; the bytes are never altered.
  Future<void> writePhoto(String fileName, Uint8List bytes);
  Future<Uint8List?> readPhoto(String fileName);
  Future<void> deletePhoto(String fileName);

  /// Writes an outgoing file (the PDF or record) and returns its path.
  Future<String> writeOutgoing(String fileName, List<int> bytes);
}

/// Everything in the app's private documents folder:
///
///     visit_proof/book.json
///     visit_proof/photos/<id>.jpg
///     visit_proof/outgoing/<report>.pdf|.json
///
/// The book is written to a temporary file and renamed over the old one, so a
/// crash or a flat battery mid-write never leaves half a book.
class FileVisitRepository implements VisitRepository {
  FileVisitRepository(this.root);

  final Directory root;

  static Future<FileVisitRepository> open() async {
    final docs = await getApplicationDocumentsDirectory();
    final root = Directory('${docs.path}/visit_proof');
    await Directory('${root.path}/photos').create(recursive: true);
    await Directory('${root.path}/outgoing').create(recursive: true);
    return FileVisitRepository(root);
  }

  File get _bookFile => File('${root.path}/book.json');
  File _photo(String name) => File('${root.path}/photos/${_safe(name)}');

  @override
  Future<VisitBook> load() async {
    final f = _bookFile;
    if (!await f.exists()) return VisitBook.empty;
    final text = await f.readAsString();
    // A book that will not parse is kept aside, never overwritten.
    try {
      return VisitBook.fromJson(
        (jsonDecode(text) as Map).cast<String, Object?>(),
      );
    } on Object catch (e) {
      // Bad JSON is a FormatException; a wrong shape is a TypeError. Either
      // way the file is set aside and the caller is told.
      await f.rename(
        '${f.path}.unreadable-${DateTime.now().millisecondsSinceEpoch}',
      );
      throw FormatException(
        'Stored visits could not be read and were set aside: $e',
      );
    }
  }

  @override
  Future<void> save(VisitBook book) async {
    final tmp = File('${_bookFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(book.toJson()), flush: true);
    await tmp.rename(_bookFile.path);
  }

  @override
  Future<void> writePhoto(String fileName, Uint8List bytes) =>
      _photo(fileName).writeAsBytes(bytes, flush: true);

  @override
  Future<Uint8List?> readPhoto(String fileName) async {
    final f = _photo(fileName);
    return await f.exists() ? f.readAsBytes() : null;
  }

  @override
  Future<void> deletePhoto(String fileName) async {
    final f = _photo(fileName);
    if (await f.exists()) await f.delete();
  }

  @override
  Future<String> writeOutgoing(String fileName, List<int> bytes) async {
    final f = File('${root.path}/outgoing/${_safe(fileName)}');
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  /// File names come from our own ids, but never let one climb directories.
  static String _safe(String name) =>
      name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
}

/// Holds everything in memory. Used by the widget tests, and as the fallback
/// when the phone will not give the app a documents folder.
class MemoryVisitRepository implements VisitRepository {
  MemoryVisitRepository([this.book = VisitBook.empty]);

  VisitBook book;
  final Map<String, Uint8List> photos = {};
  final Map<String, List<int>> outgoing = {};

  @override
  Future<VisitBook> load() async => book;

  @override
  Future<void> save(VisitBook next) async => book = next;

  @override
  Future<void> writePhoto(String fileName, Uint8List bytes) async =>
      photos[fileName] = bytes;

  @override
  Future<Uint8List?> readPhoto(String fileName) async => photos[fileName];

  @override
  Future<void> deletePhoto(String fileName) async => photos.remove(fileName);

  @override
  Future<String> writeOutgoing(String fileName, List<int> bytes) async {
    outgoing[fileName] = bytes;
    return 'memory://$fileName';
  }
}
