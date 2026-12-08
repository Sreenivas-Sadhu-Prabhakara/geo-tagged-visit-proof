import 'package:flutter/material.dart';

import '../domain/service_report.dart';
import '../domain/visit.dart';
import 'app_scope.dart';

/// Hand the phone to the customer: they read the statement, write their
/// name, and sign with a finger.
class SignatureScreen extends StatefulWidget {
  const SignatureScreen({required this.visitId, super.key});

  final String visitId;

  @override
  State<SignatureScreen> createState() => _SignatureScreenState();
}

class _SignatureScreenState extends State<SignatureScreen> {
  final _name = TextEditingController();
  final List<List<SigPoint>> _strokes = [];
  Size _pad = Size.zero;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final v = VisitScope.read(context).book.byId(widget.visitId);
    _name.text = v?.customerName ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  SigPoint _norm(Offset p) => (
    x: (p.dx / _pad.width).clamp(0.0, 1.0),
    y: (p.dy / _pad.height).clamp(0.0, 1.0),
  );

  Future<void> _save() async {
    setState(() => _saving = true);
    await VisitScope.read(context).sign(
      widget.visitId,
      strokes: [for (final s in _strokes) List.of(s)],
      aspect: _pad.width / _pad.height,
      signerName: _name.text,
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ready = _strokes.isNotEmpty && _name.text.trim().isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Customer signature')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              acceptanceStatement,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name of signer'),
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  _pad = Size(box.maxWidth, box.maxHeight);
                  return Semantics(
                    label: 'Signature pad. Sign here with your finger.',
                    child: GestureDetector(
                      key: const Key('signature-pad'),
                      onPanStart: (d) => setState(
                        () => _strokes.add([_norm(d.localPosition)]),
                      ),
                      onPanUpdate: (d) => setState(
                        () => _strokes.last.add(_norm(d.localPosition)),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: scheme.outline),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: CustomPaint(
                          painter: SignaturePainter(_strokes),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _strokes.isEmpty
                        ? null
                        : () => setState(_strokes.clear),
                    child: const Text('Clear'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: ready && !_saving ? _save : null,
                    child: const Text('Save signature'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Draws normalised strokes scaled to whatever size it is given. Always black
/// on white, like ink on the paper copy it replaces.
class SignaturePainter extends CustomPainter {
  SignaturePainter(this.strokes);

  final List<List<SigPoint>> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      if (s.isEmpty) continue;
      final path = Path()
        ..moveTo(s.first.x * size.width, s.first.y * size.height);
      for (final p in s.skip(1)) {
        path.lineTo(p.x * size.width, p.y * size.height);
      }
      if (s.length == 1) {
        canvas.drawCircle(
          Offset(s.first.x * size.width, s.first.y * size.height),
          1.5,
          paint..style = PaintingStyle.fill,
        );
        paint.style = PaintingStyle.stroke;
      } else {
        canvas.drawPath(path, paint);
      }
    }
  }

  // The stroke list is mutated in place while drawing, so always repaint.
  @override
  bool shouldRepaint(SignaturePainter oldDelegate) => true;
}
