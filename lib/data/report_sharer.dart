import 'package:share_plus/share_plus.dart';

/// Hands finished files to whatever the technician uses to send them —
/// WhatsApp, Gmail, Drive, Bluetooth. The app itself never connects anywhere;
/// "sync" is this hand-off, done whenever the technician has signal.
abstract class ReportSharer {
  /// True only when the platform reports the share went through.
  Future<bool> share({
    required List<String> paths,
    required String text,
    required String subject,
  });
}

class SystemReportSharer implements ReportSharer {
  @override
  Future<bool> share({
    required List<String> paths,
    required String text,
    required String subject,
  }) async {
    final result = await SharePlus.instance.share(
      ShareParams(
        text: text,
        subject: subject,
        files: [
          for (final p in paths)
            XFile(
              p,
              mimeType: p.endsWith('.pdf')
                  ? 'application/pdf'
                  : 'application/json',
            ),
        ],
      ),
    );
    return result.status == ShareResultStatus.success;
  }
}
