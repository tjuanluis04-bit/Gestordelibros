import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:xml/xml.dart';

import 'archive_util.dart';
import 'lang_detect.dart';
import 'name_heuristics.dart';
import 'ocr.dart';
import 'pdf_meta.dart';

/// Datos deducidos de un libro para nombrarlo.
class BookInfo {
  final String? flag;
  final String? title;
  final String? author;
  final bool needsOcr;
  final bool fromOcr; // leído de la imagen de la portada
  const BookInfo({this.flag, this.title, this.author, this.needsOcr = false, this.fromOcr = false});
}

class RawBook {
  final String text;
  final String metaTitle;
  final String metaAuthor;
  final String metaLang;
  final List<TextLine> lines;
  final bool needsText; // PDF, EPUB y DOCX sin texto copiable → Ocr
  final bool metaAuthorFirst;
  final bool fromOcr;
  const RawBook(this.text, this.metaTitle, this.metaAuthor, this.metaLang, this.lines, this.needsText,
      this.metaAuthorFirst,
      {this.fromOcr = false});
}

Future<BookInfo> analyzeBook(String path) async {
  final ext = p.extension(path).toLowerCase();
  final RawBook raw;
  switch (ext) {
    case '.pdf':
      raw = await _readPdf(path, useOcr: parseFormatted(p.basenameWithoutExtension(path)) == null);
    case '.epub':
      raw = await compute(_readEpub, path);
    case '.docx':
      raw = await compute(_readDocx, path);
    default:
      raw = await compute(_readText, path);
  }
  return interpret(p.basenameWithoutExtension(path), raw);
}

BookInfo interpret(String base, RawBook raw) {
  final kept = parseFormatted(base);
  final minLetters = raw.fromOcr ? 8 : 80;
  if (raw.needsText && letterCount(raw.text) < minLetters && kept == null) return const BookInfo(needsOcr: true);
  final file = kept == null ? fromFileName(base) : const Guess();
  final code = LangDetect.detect(raw.text) ?? LangDetect.normalize(raw.metaLang);
  var title = kept?.title ??
      cleanTitle(raw.metaTitle) ??
      (file.author != null ? cleanTitle(file.title) : null) ??
      cleanTitle(raw.fromOcr ? titleFromCover(raw.lines) : titleFromLines(raw.lines)) ??
      cleanTitle(file.title);
  final fromMeta = cleanAuthor(raw.metaAuthor);
  final fromFile = cleanAuthor(file.author);
  final author = kept?.author ??
      (raw.metaAuthorFirst ? (fromMeta ?? fromFile) : (fromFile ?? fromMeta)) ??
      cleanAuthor(authorFromLines(raw.lines, title));
  if (title != null && kept?.title == null) title = fixCaps(title, code == 'en');
  return BookInfo(flag: kept?.flag ?? LangDetect.flag(code), title: title, author: author, fromOcr: raw.fromOcr);
}

// ── lectura por formato ──

Future<RawBook> _readPdf(String path, {required bool useOcr}) async {
  final meta = await readPdfMeta(path);
  final sb = StringBuffer();
  final lines = <TextLine>[];
  final doc = await PdfDocument.openFile(path);
  try {
    final pages = doc.pages;
    final n = pages.length;
    // primeras páginas (portada) y algunas del centro (idioma)
    final order = <int>{
      for (var i = 0; i < n && i < 10; i++) i,
      for (var i = n ~/ 2; i < n && i < n ~/ 2 + 5; i++) i,
    }.toList()
      ..sort();
    var textPages = 0;
    for (final i in order) {
      final t = await pages[i].loadText();
      final full = t?.fullText ?? '';
      if (full.trim().isEmpty) continue;
      sb.writeln(full);
      if (i < 6 && textPages < 3 && t != null) lines.addAll(_pdfLines(full, t.charRects, i));
      textPages++;
    }
    // PDF escaneado: leer la portada con OCR
    if (useOcr && letterCount(sb.toString()) < 80) {
      try {
        final ocr = await ocrPdf(doc);
        return RawBook(ocr.text, meta.title, meta.author, '', ocr.lines, true, true, fromOcr: true);
      } catch (_) {}
    }
  } finally {
    doc.dispose();
  }
  return RawBook(sb.toString(), meta.title, meta.author, '', lines, true, true);
}

/// Separa en líneas y calcula el tamaño de letra de cada una.
List<TextLine> _pdfLines(String full, List<PdfRect> rects, int page) {
  final out = <TextLine>[];
  var start = 0;
  for (var k = 0; k <= full.length; k++) {
    if (k < full.length && full[k] != '\n') continue;
    final text = squash(full.substring(start, k));
    if (text.isNotEmpty) {
      var sum = 0.0;
      var count = 0;
      for (var j = start; j < k && j < rects.length; j++) {
        if (full[j].trim().isEmpty) continue;
        sum += (rects[j].top - rects[j].bottom).abs();
        count++;
      }
      out.add(TextLine(text, count == 0 ? 0.0 : sum / count, page));
    }
    start = k + 1;
  }
  return out;
}

Iterable<XmlElement> _byName(XmlNode n, String local) =>
    n.descendants.whereType<XmlElement>().where((e) => e.name.local == local);

String _firstText(XmlNode n, String local) {
  for (final e in _byName(n, local)) {
    final t = squash(e.innerText);
    if (t.isNotEmpty) return t;
  }
  return '';
}

String? _firstAttr(XmlNode n, String local, String attr) {
  for (final e in _byName(n, local)) {
    final v = e.getAttribute(attr);
    if (v != null) return v;
  }
  return null;
}

String _zipText(ArchiveFile f) => utf8.decode(archiveBytes(f), allowMalformed: true);

String _stripHtml(String html) {
  var s = html.replaceAll(RegExp(r'<(script|style|head)\b[^>]*>.*?</\1>', caseSensitive: false, dotAll: true), ' ');
  s = s.replaceAll(RegExp(r'</(p|div|h[1-6]|li|tr)>|<br\s*/?>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<[^>]+>'), ' ');
  s = s.replaceAllMapped(RegExp(r'&#(x?)([0-9a-fA-F]+);'), (m) {
    final code = int.tryParse(m[2]!, radix: m[1]!.isEmpty ? 10 : 16);
    return code == null || code > 0x10FFFF ? ' ' : String.fromCharCode(code);
  });
  return s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll(RegExp(r'&[a-zA-Z]+;'), ' ');
}

List<TextLine> _textLines(String text, int max) => [
      for (final l in const LineSplitter().convert(text).map(squash).where((l) => l.isNotEmpty).take(max))
        TextLine(l, 0, 0),
    ];

RawBook _readEpub(String path) {
  final archive = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
  ArchiveFile? find(String name) {
    final exact = archive.findFile(name);
    if (exact != null) return exact;
    final lower = name.toLowerCase();
    for (final f in archive.files) {
      if (f.name.toLowerCase() == lower) return f;
    }
    return null;
  }

  final container = find('META-INF/container.xml');
  if (container == null) throw const FormatException('EPUB no válido');
  final root = _firstAttr(XmlDocument.parse(_zipText(container)), 'rootfile', 'full-path');
  final opfFile = root == null ? null : find(root);
  if (opfFile == null) throw const FormatException('EPUB sin OPF');
  final opf = XmlDocument.parse(_zipText(opfFile));
  final dir = p.posix.dirname(root!);

  final hrefs = <String, String>{};
  for (final e in _byName(opf, 'item')) {
    final id = e.getAttribute('id');
    final h = e.getAttribute('href');
    if (id != null && h != null) hrefs[id] = h;
  }
  final sb = StringBuffer();
  final lines = <TextLine>[];
  var docs = 0;
  for (final ref in _byName(opf, 'itemref')) {
    final href = hrefs[ref.getAttribute('idref')];
    if (href == null) continue;
    var full = href.split('#').first;
    try {
      full = Uri.decodeFull(full);
    } catch (_) {}
    if (dir != '.') full = p.posix.join(dir, full);
    final f = find(p.posix.normalize(full));
    if (f == null) continue;
    final text = _stripHtml(_zipText(f));
    if (text.trim().isEmpty) continue;
    sb.writeln(text);
    if (docs < 3) lines.addAll(_textLines(text, 30));
    docs++;
    if (sb.length > 30000 || docs >= 30) break;
  }
  return RawBook(sb.toString(), _firstText(opf, 'title'), _firstText(opf, 'creator'), _firstText(opf, 'language'),
      lines, true, true);
}

RawBook _readDocx(String path) {
  final archive = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
  final body = archive.findFile('word/document.xml');
  if (body == null) throw const FormatException('DOCX no válido');
  final doc = XmlDocument.parse(_zipText(body));
  final sb = StringBuffer();
  final lines = <TextLine>[];
  for (final para in _byName(doc, 'p')) {
    final text = squash(_byName(para, 't').map((e) => e.innerText).join());
    if (text.isEmpty) continue;
    sb.writeln(text);
    if (lines.length < 80) {
      final style = _firstAttr(para, 'pStyle', 'w:val')?.toLowerCase() ?? '';
      var size = 1.0;
      if (style == 'title' || style == 'ttulo' || style == 'título') size = 3.0;
      if (style == 'heading1' || style == 'ttulo1') size = 2.0;
      lines.add(TextLine(text, size, 0));
    }
    if (sb.length > 30000) break;
  }
  var title = '', author = '', lang = '';
  final core = archive.findFile('docProps/core.xml');
  if (core != null) {
    try {
      final c = XmlDocument.parse(_zipText(core));
      title = _firstText(c, 'title');
      author = _firstText(c, 'creator');
      lang = _firstText(c, 'language');
    } catch (_) {}
  }
  return RawBook(sb.toString(), title, author, lang, lines, true, false);
}

RawBook _readText(String path) {
  final bytes = File(path).readAsBytesSync();
  final head = bytes.length > 60000 ? bytes.sublist(0, 60000) : bytes;
  final text = utf8.decode(head, allowMalformed: true);
  final lines = <TextLine>[];
  for (final l in const LineSplitter().convert(text)) {
    final t = squash(l);
    if (t.isEmpty) continue;
    final heading = t.startsWith('# ');
    lines.add(TextLine(heading ? t.substring(2) : t, heading ? 3.0 : 1.0, 0));
    if (lines.length >= 80) break;
  }
  return RawBook(text, '', '', '', lines, false, true);
}
