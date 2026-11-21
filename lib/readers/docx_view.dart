import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../services/archive_util.dart';
import '../widgets/book_header.dart';

class _Run {
  final String text;
  final bool bold;
  final bool italic;
  _Run(this.text, this.bold, this.italic);
}

class _Para {
  final List<_Run> runs;
  final int heading;
  final bool bullet;
  _Para(this.runs, this.heading, this.bullet);
}

class _DocxData {
  final List<_Para> paras;
  final Uint8List? cover;
  final String title;
  final String author;
  _DocxData(this.paras, this.cover, this.title, this.author);
}

bool _on(XmlElement? e) {
  if (e == null) return false;
  final v = e.getAttribute('w:val');
  return v != '0' && v != 'false';
}

String _clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

String _core(XmlDocument doc, String local) {
  for (final e in doc.descendants.whereType<XmlElement>()) {
    if (e.name.local == local) {
      final t = _clean(e.innerText);
      if (t.isNotEmpty) return t;
    }
  }
  return '';
}

/// Se ejecuta en un isolate para no bloquear la interfaz con documentos grandes.
_DocxData _parseDocxFile(String path) {
  final bytes = File(path).readAsBytesSync();
  final archive = ZipDecoder().decodeBytes(bytes);
  final f = archive.findFile('word/document.xml');
  if (f == null) throw const FormatException('DOCX no válido');
  final doc = XmlDocument.parse(utf8.decode(archiveBytes(f), allowMalformed: true));

  // relaciones (para localizar imágenes)
  final rels = <String, String>{};
  final rf = archive.findFile('word/_rels/document.xml.rels');
  if (rf != null) {
    try {
      final rd = XmlDocument.parse(utf8.decode(archiveBytes(rf), allowMalformed: true));
      for (final r in rd.findAllElements('Relationship')) {
        final id = r.getAttribute('Id');
        final t = r.getAttribute('Target');
        if (id != null && t != null) rels[id] = t;
      }
    } catch (_) {}
  }

  final paras = <_Para>[];
  String? coverRid;
  var idx = 0;
  for (final para in doc.findAllElements('w:p')) {
    if (coverRid == null && idx < 15) {
      for (final b in para.descendants.whereType<XmlElement>()) {
        if (b.name.local == 'blip') {
          coverRid = b.getAttribute('r:embed');
          if (coverRid != null) break;
        }
      }
    }
    idx++;

    final pPr = para.getElement('w:pPr');
    final style = pPr?.getElement('w:pStyle')?.getAttribute('w:val')?.toLowerCase() ?? '';
    var heading = 0;
    if (style.startsWith('heading') || style.startsWith('ttulo') || style.startsWith('título')) {
      heading = int.tryParse(RegExp(r'\d').firstMatch(style)?.group(0) ?? '') ?? 1;
    } else if (style == 'title') {
      heading = 1;
    }
    final bullet = pPr?.getElement('w:numPr') != null;
    final runs = <_Run>[];
    for (final r in para.findAllElements('w:r')) {
      final rPr = r.getElement('w:rPr');
      final sb = StringBuffer();
      for (final c in r.childElements) {
        switch (c.name.local) {
          case 't':
            sb.write(c.innerText);
          case 'tab':
            sb.write('\t');
          case 'br':
            sb.write('\n');
        }
      }
      if (sb.isNotEmpty) runs.add(_Run(sb.toString(), _on(rPr?.getElement('w:b')), _on(rPr?.getElement('w:i'))));
    }
    paras.add(_Para(runs, heading, bullet));
  }

  // portada: primera imagen grande dentro de los primeros párrafos
  Uint8List? cover;
  try {
    if (coverRid != null) {
      final t = rels[coverRid];
      if (t != null) {
        final full = p.posix.normalize(t.startsWith('/') ? t.substring(1) : 'word/$t');
        final cf = archive.findFile(full);
        if (cf != null) {
          final b = archiveBytes(cf);
          if (b.length > 15 * 1024) cover = Uint8List.fromList(b);
        }
      }
    }
  } catch (_) {}

  // metadatos
  var title = '';
  var author = '';
  try {
    final cf = archive.findFile('docProps/core.xml');
    if (cf != null) {
      final cd = XmlDocument.parse(utf8.decode(archiveBytes(cf), allowMalformed: true));
      title = _core(cd, 'title');
      author = _core(cd, 'creator');
    }
  } catch (_) {}

  return _DocxData(paras, cover, title, author);
}

class DocxView extends StatefulWidget {
  final String path;
  final double fontSize;
  const DocxView({super.key, required this.path, required this.fontSize});

  @override
  State<DocxView> createState() => _DocxViewState();
}

class _DocxViewState extends State<DocxView> {
  late final Future<_DocxData> _future = compute(_parseDocxFile, widget.path);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return FutureBuilder<_DocxData>(
      future: _future,
      builder: (_, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError || snap.data == null) {
          return Center(child: Text('No se pudo abrir el DOCX', style: TextStyle(color: cs.error)));
        }
        final d = snap.data!;
        final showHeader = d.cover != null || d.title.isNotEmpty || d.author.isNotEmpty;
        final headerTitle = d.title.isNotEmpty ? d.title : p.basenameWithoutExtension(widget.path);
        final base = TextStyle(fontSize: widget.fontSize, height: 1.55, color: cs.onSurface);
        final offset = showHeader ? 1 : 0;
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          itemCount: d.paras.length + offset,
          itemBuilder: (_, i) {
            if (showHeader && i == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: BookHeader(cover: d.cover, title: headerTitle, author: d.author),
              );
            }
            final para = d.paras[i - offset];
            if (para.runs.isEmpty) return SizedBox(height: widget.fontSize * .6);
            final scale = para.heading == 0 ? 1.0 : (para.heading == 1 ? 1.5 : (para.heading == 2 ? 1.3 : 1.15));
            return Padding(
              padding: EdgeInsets.only(bottom: 10, top: para.heading > 0 ? 8 : 0),
              child: Text.rich(
                TextSpan(
                  style: base.copyWith(
                    fontSize: widget.fontSize * scale,
                    fontWeight: para.heading > 0 ? FontWeight.w700 : null,
                  ),
                  children: [
                    if (para.bullet) const TextSpan(text: '•  '),
                    for (final r in para.runs)
                      TextSpan(
                        text: r.text,
                        style: TextStyle(
                          fontWeight: r.bold ? FontWeight.w700 : null,
                          fontStyle: r.italic ? FontStyle.italic : null,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
