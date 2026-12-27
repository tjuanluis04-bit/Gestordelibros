import 'dart:convert';

import 'book_info.dart';

const _substitutes = {'\\': '-', '*': '∗', '?': '？', '"': "'", '<': '‹', '>': '›', '|': '-', '/': '-'};

/// ":" pasa a ";" y los símbolos que el teléfono rechaza se sustituyen por otros parecidos.
String sanitizePart(String s, Set<String> forbidden) {
  var t = s.replaceAll(':', ';');
  for (final c in {...forbidden, '/'}) {
    t = t.replaceAll(c, _substitutes[c] ?? '-');
  }
  return t.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim().replaceAll(RegExp(r'^\.+'), '');
}

/// Formato: "Bandera | Título (Autor)". "❔" en lo que falte.
String buildAutoName(BookInfo info, Set<String> forbidden) {
  if (info.needsOcr) return 'Ocr';
  if (info.flag == null && info.title == null && info.author == null) return 'Indefinido';
  final sep = forbidden.contains('|') ? '｜' : '|';
  var title = info.title == null ? '❔' : sanitizePart(info.title!, forbidden);
  var author = info.author == null ? '❔' : sanitizePart(info.author!, forbidden);
  if (title.isEmpty) title = '❔';
  if (author.isEmpty) author = '❔';
  final head = '${info.flag ?? '❔'} $sep ';
  final tail = ' ($author)';
  var out = title;
  var runes = title.runes.toList();
  // límite de Android: 255 bytes por nombre
  while (utf8.encode('$head$out$tail').length > 220 && runes.length > 8) {
    runes = runes.sublist(0, runes.length - 1);
    out = '${String.fromCharCodes(runes).trimRight()}…';
  }
  return '$head$out$tail';
}
