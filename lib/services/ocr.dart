import 'dart:io';
import 'dart:ui' as ui;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart' as mlkit;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import 'lang_detect.dart';
import 'name_heuristics.dart';

class OcrResult {
  final String text;
  final List<TextLine> lines;
  const OcrResult(this.text, this.lines);
}

/// Lee con OCR (en el teléfono, sin internet) las primeras páginas de un PDF
/// escaneado y, si no basta para saber el idioma, dos páginas del centro.
Future<OcrResult> ocrPdf(PdfDocument doc) async {
  final recognizer = mlkit.TextRecognizer(script: mlkit.TextRecognitionScript.latin);
  final tmp = await getTemporaryDirectory();
  final sb = StringBuffer();
  final lines = <TextLine>[];

  Future<void> read(int i, {required bool keepLines}) async {
    final png = await _renderPage(doc.pages[i], '${tmp.path}/ocr_$i.png');
    if (png == null) return;
    try {
      final result = await recognizer.processImage(mlkit.InputImage.fromFilePath(png.path));
      sb.writeln(result.text);
      if (!keepLines) return;
      final found = [for (final block in result.blocks) ...block.lines]
        ..sort((a, b) => a.boundingBox.top.compareTo(b.boundingBox.top));
      for (final line in found) {
        final t = squash(line.text);
        if (t.isNotEmpty) lines.add(TextLine(t, line.boundingBox.height, i));
      }
    } finally {
      if (await png.exists()) await png.delete();
    }
  }

  try {
    final n = doc.pages.length;
    for (var i = 0; i < n && i < 4; i++) {
      await read(i, keepLines: true);
    }
    if (n > 4 && LangDetect.detect(sb.toString()) == null) {
      for (var i = n ~/ 2; i < n && i < n ~/ 2 + 2; i++) {
        await read(i, keepLines: false);
      }
    }
  } finally {
    await recognizer.close();
  }
  return OcrResult(sb.toString(), lines);
}

/// Dibuja la página como PNG (lado largo ≈ 2200 px).
Future<File?> _renderPage(PdfPage page, String outPath) async {
  final longSide = page.width > page.height ? page.width : page.height;
  final scale = 2200 / longSide;
  final image = await page.render(fullWidth: page.width * scale, fullHeight: page.height * scale);
  if (image == null) return null;
  ui.Image? picture;
  try {
    picture = await image.createImage();
    final data = await picture.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return null;
    return await File(outPath).writeAsBytes(data.buffer.asUint8List(), flush: true);
  } finally {
    picture?.dispose();
    image.dispose();
  }
}
