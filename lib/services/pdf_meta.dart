import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

class PdfMeta {
  final String title;
  final String author;
  const PdfMeta(this.title, this.author);
}

Future<PdfMeta> readPdfMeta(String path) => compute(_readMeta, path);

PdfMeta _readMeta(String path) {
  try {
    final f = File(path);
    final len = f.lengthSync();
    const chunk = 2 * 1024 * 1024;
    final raf = f.openSync();
    List<int> bytes;
    try {
      if (len <= chunk * 2) {
        bytes = raf.readSync(len);
      } else {
        final head = raf.readSync(chunk);
        raf.setPositionSync(len - chunk);
        final tail = raf.readSync(chunk);
        bytes = [...head, ...tail];
      }
    } finally {
      raf.closeSync();
    }
    final s = latin1.decode(bytes);

    // 1) Diccionario Info del PDF
    var author = _firstString(s, '/Author', requireNear: false);
    var title = '';
    final markers = <int>[];
    for (final m in RegExp(r'/(Author|Producer|Creator|CreationDate)\b').allMatches(s)) {
      markers.add(m.start);
    }
    if (markers.isNotEmpty) {
      for (final m in RegExp(r'/Title\s*[(<]').allMatches(s)) {
        final near = markers.any((x) => (x - m.start).abs() < 1500);
        if (!near) continue;
        final t = _readString(s, m.end - 1);
        if (t.trim().isNotEmpty) {
          title = t.trim();
          break;
        }
      }
    }

    // 2) XMP (texto UTF-8 plano) como respaldo
    if (title.isEmpty || author.isEmpty) {
      final u = utf8.decode(bytes, allowMalformed: true);
      if (title.isEmpty) title = _xmp(u, 'dc:title');
      if (author.isEmpty) author = _xmp(u, 'dc:creator');
    }
    return PdfMeta(title.trim(), author.trim());
  } catch (_) {
    return const PdfMeta('', '');
  }
}

String _firstString(String s, String key, {required bool requireNear}) {
  for (final m in RegExp('${RegExp.escape(key)}\\s*[(<]').allMatches(s)) {
    final t = _readString(s, m.end - 1);
    if (t.trim().isNotEmpty) return t.trim();
  }
  return '';
}

String _xmp(String u, String tag) {
  final m = RegExp('<$tag>(.*?)</$tag>', dotAll: true).firstMatch(u);
  if (m == null) return '';
  final li = RegExp(r'<rdf:li[^>]*>(.*?)</rdf:li>', dotAll: true).firstMatch(m.group(1)!);
  final raw = (li?.group(1) ?? m.group(1)!).replaceAll(RegExp(r'<[^>]+>'), '');
  return raw
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .trim();
}

/// Lee una cadena PDF que empieza en [i] con '(' (literal) o '<' (hex).
String _readString(String s, int i) {
  final out = <int>[];
  if (s[i] == '(') {
    var depth = 1;
    var j = i + 1;
    while (j < s.length && depth > 0) {
      final c = s.codeUnitAt(j);
      if (c == 0x5C) {
        j++;
        if (j >= s.length) break;
        final e = s[j];
        switch (e) {
          case 'n':
            out.add(10);
          case 'r':
            out.add(13);
          case 't':
            out.add(9);
          case 'b':
            out.add(8);
          case 'f':
            out.add(12);
          case '\n':
            break;
          case '\r':
            if (j + 1 < s.length && s[j + 1] == '\n') j++;
          default:
            if (RegExp(r'[0-7]').hasMatch(e)) {
              var k = j;
              var v = 0;
              var n = 0;
              while (k < s.length && n < 3 && RegExp(r'[0-7]').hasMatch(s[k])) {
                v = v * 8 + int.parse(s[k]);
                k++;
                n++;
              }
              out.add(v & 0xFF);
              j = k - 1;
            } else {
              out.add(e.codeUnitAt(0) & 0xFF);
            }
        }
      } else if (c == 0x28) {
        depth++;
        out.add(c);
      } else if (c == 0x29) {
        depth--;
        if (depth > 0) out.add(c);
      } else {
        out.add(c & 0xFF);
      }
      j++;
      if (out.length > 2000) break;
    }
  } else {
    final end = s.indexOf('>', i);
    if (end < 0) return '';
    final hex = s.substring(i + 1, end).replaceAll(RegExp(r'\s'), '');
    for (var k = 0; k + 1 < hex.length; k += 2) {
      final v = int.tryParse(hex.substring(k, k + 2), radix: 16);
      if (v == null) return '';
      out.add(v);
    }
  }
  return _decode(out);
}

String _decode(List<int> b) {
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
    final units = <int>[];
    for (var i = 2; i + 1 < b.length; i += 2) {
      units.add((b[i] << 8) | b[i + 1]);
    }
    return String.fromCharCodes(units);
  }
  if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
    final units = <int>[];
    for (var i = 2; i + 1 < b.length; i += 2) {
      units.add((b[i + 1] << 8) | b[i]);
    }
    return String.fromCharCodes(units);
  }
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
    return utf8.decode(b.sublist(3), allowMalformed: true);
  }
  try {
    final u = utf8.decode(b);
    if (u.runes.any((r) => r > 127)) return u;
  } catch (_) {}
  return latin1.decode(b);
}
