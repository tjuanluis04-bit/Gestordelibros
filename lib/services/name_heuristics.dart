/// Reglas para deducir título y autor (nombre del archivo, metadatos y portada).
class Guess {
  final String? flag;
  final String? title;
  final String? author;
  const Guess({this.flag, this.title, this.author});
}

class TextLine {
  final String text;
  final double size; // 0 si se desconoce
  final int page;
  const TextLine(this.text, this.size, this.page);
}

String squash(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

int letterCount(String s) => RegExp(r'\p{L}', unicode: true).allMatches(s).length;

List<String> _words(String s) =>
    RegExp(r'\p{L}+', unicode: true).allMatches(s.toLowerCase()).map((m) => m[0]!).toList();

bool _has(String s, Set<String> set) => _words(s).any(set.contains);

bool _startsUpper(String s) => RegExp(r'^\p{Lu}', unicode: true).hasMatch(s);

final _junkTitle = RegExp(
  r'^(untitled|sin t[ií]tulo|documento?[\s\d]*|doc[\s\d]*|book|e-?book|libro|title|t[ií]tulo|new (microsoft )?(word )?document.*|nuevo documento.*|presentaci[oó]n[\s\d]*|powerpoint.*|scan.*|escaneo.*|camscanner.*|output|unknown|desconocido|archivo[\s\d]*|copia[\s\d]*|img[\s_-]?\d+.*|doc-\d{8}-wa\d+.*|[\d\s._-]+|[a-f0-9-]{16,})$',
  caseSensitive: false,
);

final _junkAuthor = RegExp(
  r'^(admin\w*|usuario[\s\d]*|user[\s\d]*|owner|pc[\s\d]*|hp[\s\d]*|dell|lenovo|acer|asus|toshiba|sony|samsung|huawei|xiaomi|apple|windows.*|microsoft.*|office.*|unknown|desconocido|autor|author|default|scanner|camscanner|root|guest|invitado|test|cliente|estudiante|alumno|personal|home|inicio)$',
  caseSensitive: false,
);

const _notNameWords = {
  'el', 'los', 'las', 'un', 'una', 'como', 'para', 'con', 'sin', 'por', 'the', 'of', 'and', 'to', 'in', 'for', 'on',
  'editorial', 'ediciones', 'edicion', 'edición', 'press', 'books', 'university', 'universidad', 'publishing',
  'publisher', 'copyright', 'capítulo', 'capitulo', 'chapter', 'parte', 'primera', 'segunda', 'libro', 'tomo', 'volumen',
};

const _titleWords = {
  'el', 'la', 'los', 'las', 'un', 'una', 'de', 'del', 'y', 'en', 'con', 'para', 'por', 'como', 'the', 'of', 'and', 'to',
  'in', 'for', 'on',
};

const _notAuthorParens = {
  'novela', 'completo', 'completa', 'español', 'spanish', 'english', 'edition', 'edición', 'edicion', 'ebook', 'pdf',
  'epub', 'vol', 'tomo', 'parte', 'saga', 'serie', 'libro', 'trilogía', 'ilustrado', 'resumen', 'copia', 'final',
};

final _nameWord = RegExp(r'''^(\p{Lu}[\p{L}'’.-]*|de|del|la|van|von|der|da|di|le|y|e)$''', unicode: true);
final _lastFirst = RegExp(
  r'''^\p{Lu}[\p{L}'’-]+(\s\p{Lu}[\p{L}'’-]+)?,\s*(\p{Lu}[\p{L}.'’-]*\s*){1,4}$''',
  unicode: true,
);

bool looksLikeName(String s) {
  final w = squash(s).split(' ');
  if (w.length < 2 || w.length > 5 || !_startsUpper(w.first)) return false;
  return w.every(_nameWord.hasMatch) && !_has(s, _notNameWords);
}

bool _isTitleLike(String s) =>
    _has(s, _titleWords) || RegExp(r'[\d¿?¡!:]').hasMatch(s) || _words(s).length >= 5;

/// Convierte "TODO EN MAYÚSCULAS" a mayúsculas normales.
String fixCaps(String t, bool everyWord) {
  final letters = t.replaceAll(RegExp(r'[^\p{L}]', unicode: true), '');
  if (letters.length < 4 || letters != letters.toUpperCase() || letters == letters.toLowerCase()) return t;
  const minor = {'de', 'del', 'la', 'el', 'las', 'los', 'y', 'e', 'en', 'a', 'of', 'the', 'and', 'in', 'to', 'on', 'for', 'van', 'von'};
  final words = t.toLowerCase().split(' ');
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    if (w.isEmpty) continue;
    if (i == 0 || (everyWord && !minor.contains(w))) words[i] = w[0].toUpperCase() + w.substring(1);
  }
  return words.join(' ');
}

String? cleanTitle(String? s) {
  if (s == null) return null;
  var t = squash(s.replaceAll('_', ' '));
  t = t.replaceFirst(RegExp(r'^microsoft (word|powerpoint|excel) - ', caseSensitive: false), '');
  t = t.replaceFirst(RegExp(r'\.(docx?|pdf|indd|rtf|pub|tex|odt|epub|qxd|p65)$', caseSensitive: false), '');
  t = t.replaceAll(RegExp(r'''^["“”«»'\s]+|["“”«»'\s]+$'''), '');
  t = t.replaceAll(RegExp(r'[\s.,;:\-–—]+$'), '');
  if (t.length < 2 || t.length > 200 || letterCount(t) < 2) return null;
  if (_junkTitle.hasMatch(t) || t.contains('://') || t.toLowerCase().startsWith('www.')) return null;
  return t;
}

String? cleanAuthor(String? s) {
  if (s == null) return null;
  final parts = squash(s.replaceAll('_', ' '))
      .split(RegExp(r'\s*;\s*|\s+&\s+|\s+and\s+|\s+/\s+'))
      .where((x) => x.trim().isNotEmpty)
      .toList();
  final names = <String>[];
  for (final part in parts.take(2)) {
    var n = part.trim();
    final c = n.split(',');
    if (c.length == 2 && c[1].trim().isNotEmpty && c[1].trim().split(' ').length <= 4 && c[0].trim().split(' ').length <= 3) {
      n = '${c[1].trim()} ${c[0].trim()}'; // "Tolkien, J. R. R." → "J. R. R. Tolkien"
    }
    n = n.replaceAll(RegExp(r'[()\[\]]'), '').replaceAll(RegExp(r'^[\s.,;:\-]+|[\s,;:\-]+$'), '');
    if (letterCount(n) < 2 || n.length > 60 || _junkAuthor.hasMatch(n)) continue;
    if (n.contains('@') || n.contains('www.') || n.contains('://')) continue;
    names.add(fixCaps(n, true));
  }
  return names.isEmpty ? null : names.join(' & ');
}

/// Nombre que ya tiene el formato "Bandera | Título (Autor)": se respeta.
Guess? parseFormatted(String base) {
  final m = RegExp(
    r'^([\u{1F1E6}-\u{1F1FF}]{2}|❔)\s*[|｜]\s*(.*?)\s*\(([^()]*)\)(?:\s*\(\d{1,3}\))?$',
    unicode: true,
  ).firstMatch(base.trim());
  if (m == null) return null;
  String? value(String x) => x.trim().isEmpty || x.trim() == '❔' ? null : x.trim();
  return Guess(flag: value(m[1]!), title: value(m[2]!), author: value(m[3]!));
}

Guess fromFileName(String base) {
  var s = base.replaceAll('_', ' ').replaceFirst(RegExp(r'\s*\(\d{1,3}\)$'), '');
  s = s.replaceAll(
      RegExp(r'[(\[{][^)\]}]*(z-?lib|libgen|pdfdrive|anna.?s.?archive|\.com|\.org|\.net|www\.|epub|\bpdf\b|ebook|retail)[^)\]}]*[)\]}]',
          caseSensitive: false),
      ' ');
  s = s.replaceAll(
      RegExp(r'\b(z-?lib(\.org)?|libgen(\.[a-z]+)?|pdfdrive(\.com)?|anna.?s.?archive)\b', caseSensitive: false), ' ');
  s = squash(s).replaceAll(RegExp(r'^[-–—\s.]+|[-–—\s]+$'), '');
  if (s.isEmpty) return const Guess();

  final par = RegExp(r'^(.{2,}?)\s*\(([^()]{3,60})\)$').firstMatch(s);
  if (par != null) {
    final a = par[2]!.trim();
    final single = RegExp(r'''^\p{Lu}[\p{L}'’.-]{2,}$''', unicode: true).hasMatch(a) &&
        !_notAuthorParens.contains(a.toLowerCase());
    if (single || looksLikeName(a) || _lastFirst.hasMatch(a)) return Guess(title: par[1], author: a);
  }
  final by = RegExp(r'^(.{2,}?)\s+(?:by|por)\s+(.{3,60})$', caseSensitive: false).firstMatch(s);
  if (by != null && looksLikeName(by[2]!)) return Guess(title: by[1], author: by[2]);

  final parts = s.split(RegExp(r'\s+[-–—]\s+'));
  if (parts.length >= 2) {
    final first = parts.first.trim(), last = parts.last.trim();
    final firstOk = looksLikeName(first) || _lastFirst.hasMatch(first);
    final lastIsName = looksLikeName(last) || _lastFirst.hasMatch(last);
    final lastOk = lastIsName || (!_isTitleLike(last) && _words(last).length <= 4 && _startsUpper(last));
    if (firstOk && !lastOk) return Guess(title: parts.sublist(1).join(' - '), author: first);
    if (lastOk) return Guess(title: parts.sublist(0, parts.length - 1).join(' - '), author: last);
  }
  return Guess(title: s);
}

final _skipLine = RegExp(
  r'^(isbn|copyright|©|[ií]ndice|contenido|contents|table of contents|cap[ií]tulo|chapter|pr[oó]logo|prefacio|introducci[oó]n|dedicatoria|www\.|https?:)',
  caseSensitive: false,
);

/// El texto más grande de las primeras páginas suele ser el título.
String? titleFromLines(List<TextLine> lines) {
  final c = lines
      .where((l) =>
          letterCount(l.text) >= 3 &&
          l.text.length <= 100 &&
          !l.text.contains('@') &&
          !_skipLine.hasMatch(l.text.trim()) &&
          cleanTitle(l.text) != null)
      .toList();
  if (c.isEmpty) return null;
  final sized = c.where((l) => l.size > 0).toList();
  if (sized.isEmpty) return _words(c.first.text).length <= 12 ? c.first.text : null;
  final sizes = lines.where((l) => l.size > 0).map((l) => l.size).toList()..sort();
  final median = sizes[sizes.length ~/ 2];
  var best = sized.first;
  for (final l in sized.take(40)) {
    if (l.size > best.size + .01) best = l;
  }
  if (best.size < median * 1.25) return null;
  final parts = [best.text];
  for (var i = c.indexOf(best) + 1; i < c.length && parts.length < 3; i++) {
    if (c[i].page != best.page || c[i].size < best.size * .9) break;
    parts.add(c[i].text);
  }
  return squash(parts.join(' '));
}

/// Portada leída por OCR: el texto más grande y las líneas vecinas de tamaño parecido.
String? titleFromCover(List<TextLine> lines) {
  final c = lines
      .where((l) =>
          letterCount(l.text) >= 2 &&
          l.text.length <= 80 &&
          !l.text.contains('@') &&
          !_skipLine.hasMatch(l.text.trim()))
      .toList();
  if (c.isEmpty) return null;
  final pages = c.map((l) => l.page).toSet().take(3).toSet();
  var best = c.first;
  for (final l in c) {
    if (pages.contains(l.page) && l.size > best.size * 1.1) best = l;
  }
  final cover = c.where((l) => l.page == best.page).toList();
  final bi = cover.indexOf(best);
  bool fits(TextLine l) => l.size >= best.size * .55 && !looksLikeName(l.text);
  var start = bi;
  while (start > 0 && bi - start < 3 && fits(cover[start - 1])) {
    start--;
  }
  var end = bi;
  while (end < cover.length - 1 && end - start < 3 && fits(cover[end + 1])) {
    end++;
  }
  return squash(cover.sublist(start, end + 1).map((l) => l.text).join(' '));
}

String? authorFromLines(List<TextLine> lines, String? title) {
  final by = RegExp(r'^(?:por|by|autor|autora|author|escrito por|written by|von|par)\s*:?\s+(.{3,60})$',
      caseSensitive: false);
  for (final l in lines.take(80)) {
    final m = by.firstMatch(l.text.trim());
    if (m != null && looksLikeName(m[1]!)) return m[1];
  }
  if (lines.isEmpty) return null;
  final page = lines.first.page;
  final t = (title ?? '').toLowerCase();
  for (final l in lines.where((x) => x.page == page).take(12)) {
    final s = l.text.trim();
    if (looksLikeName(s) && !t.contains(s.toLowerCase()) && !s.toLowerCase().contains(t.isEmpty ? '\u0000' : t)) {
      return s;
    }
  }
  return null;
}
