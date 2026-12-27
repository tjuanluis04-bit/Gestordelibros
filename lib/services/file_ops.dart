import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'fs_rules.dart';
import 'volumes.dart';

const storageRoot = '/storage/emulated/0';
const bookExtensions = {'.pdf', '.epub', '.docx', '.txt', '.md'};

enum SortMode { name, date, size }

class Counts {
  final int direct;
  final int nested;
  Counts(this.direct, this.nested);
}

class Entry {
  final FileSystemEntity entity;
  final bool isDir;
  final String name;
  final int size;
  final DateTime modified;
  int direct = 0;
  int nested = 0;
  bool counted = false;

  Entry(this.entity, this.isDir, this.name, this.size, this.modified);

  String get path => entity.path;
  String get ext => p.extension(name).toLowerCase();
  String get title => isDir ? name : p.basenameWithoutExtension(name);
}

int naturalCompare(String a, String b) {
  final re = RegExp(r'(\d+)|(\D+)');
  final ma = re.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final mb = re.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < ma.length && i < mb.length; i++) {
    final x = ma[i], y = mb[i];
    final nx = int.tryParse(x), ny = int.tryParse(y);
    final c = (nx != null && ny != null) ? nx.compareTo(ny) : x.compareTo(y);
    if (c != 0) return c;
  }
  return ma.length.compareTo(mb.length);
}

String formatSize(int b) {
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(0)} KB';
  if (b < 1073741824) return '${(b / 1048576).toStringAsFixed(1)} MB';
  return '${(b / 1073741824).toStringAsFixed(2)} GB';
}

String formatDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

String errorText(Object e) {
  if (e is FileSystemException) {
    final os = e.osError?.message;
    final msg = e.message.isNotEmpty ? e.message : 'Error de archivo';
    return os != null && os.isNotEmpty ? '$msg ($os)' : msg;
  }
  return e.toString();
}

class FileOps {
  static Future<List<Entry>> list(String dir, SortMode sort) async {
    final out = <Entry>[];
    await for (final e in Directory(dir).list(followLinks: false)) {
      final name = p.basename(e.path);
      if (name.startsWith('.')) continue;
      final isDir = e is Directory;
      final isBook = e is File && bookExtensions.contains(p.extension(name).toLowerCase());
      if (!isDir && !isBook) continue;
      final st = await e.stat();
      out.add(Entry(e, isDir, name, st.size, st.modified));
    }
    out.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      switch (sort) {
        case SortMode.date:
          return b.modified.compareTo(a.modified);
        case SortMode.size:
          return b.size.compareTo(a.size);
        case SortMode.name:
          return naturalCompare(a.name, b.name);
      }
    });
    return out;
  }

  /// Cuenta libros directos y en subcarpetas (con tope para no bloquearse en carpetas enormes).
  static Future<Counts> countTree(String dir, {int maxEntries = 5000, int maxDepth = 8}) async {
    var direct = 0, nested = 0, visited = 0;
    final dirs = <String>[dir];
    final depths = <int>[0];
    while (dirs.isNotEmpty) {
      final d = dirs.removeLast();
      final depth = depths.removeLast();
      try {
        await for (final e in Directory(d).list(followLinks: false)) {
          if (++visited > maxEntries) return Counts(direct, nested);
          final name = p.basename(e.path);
          if (name.startsWith('.')) continue;
          if (e is Directory) {
            if (depth < maxDepth) {
              dirs.add(e.path);
              depths.add(depth + 1);
            }
          } else if (e is File && bookExtensions.contains(p.extension(name).toLowerCase())) {
            if (depth == 0) {
              direct++;
            } else {
              nested++;
            }
          }
        }
      } catch (_) {}
    }
    return Counts(direct, nested);
  }

  static Future<bool> hasSubdirs(String dir) async {
    try {
      await for (final e in Directory(dir).list(followLinks: false)) {
        if (e is Directory && !p.basename(e.path).startsWith('.')) return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<List<Directory>> subdirs(String dir) async {
    final r = <Directory>[];
    await for (final e in Directory(dir).list(followLinks: false)) {
      if (e is Directory && !p.basename(e.path).startsWith('.')) r.add(e);
    }
    r.sort((a, b) => naturalCompare(p.basename(a.path), p.basename(b.path)));
    return r;
  }

  static String? validateName(String n, {bool fat = false}) {
    final t = n.trim();
    if (t.isEmpty) return 'El nombre no puede estar vacío';
    final bad = FsRules.forbidden(sd: fat).where((c) => t.contains(c)).toList();
    if (t.contains('/') && !bad.contains('/')) bad.add('/');
    if (bad.isNotEmpty) {
      return 'No se puede usar: ${bad.join('  ')}${bad.contains('|') ? '  (usa ｜)' : ''}';
    }
    if (t.contains('\u0000')) return 'Nombre no válido';
    if (t.startsWith('.')) return 'No puede empezar con punto: quedaría oculto';
    if (utf8.encode(t).length > 240) return 'Nombre demasiado largo';
    if (fat && t.endsWith('.')) return 'En la tarjeta SD no puede terminar en punto';
    return null;
  }

  static Future<String> rename(String path, String newBase) async {
    final err = validateName(newBase, fat: Volumes.of(path).isSd);
    if (err != null) throw FileSystemException(err);
    final target = p.join(p.dirname(path), newBase.trim() + p.extension(path));
    if (target == path) return path;
    if (await FileSystemEntity.type(target) != FileSystemEntityType.notFound) {
      throw const FileSystemException('Ya existe un archivo con ese nombre');
    }
    final f = File(path);
    try {
      await f.rename(target);
    } on FileSystemException catch (e) {
      // Algunos sistemas de archivos de Android rechazan rename(); copiar y borrar suele funcionar.
      final reason = e.osError?.message ?? e.message;
      try {
        await f.copy(target);
      } catch (_) {
        throw FileSystemException('No se pudo renombrar ($reason)');
      }
      try {
        await f.delete();
      } catch (_) {
        try {
          await File(target).delete();
        } catch (_) {}
        throw FileSystemException('No se pudo completar el cambio de nombre ($reason)');
      }
    }
    return target;
  }

  // ── carpetas ──
  static Future<String> createDir(String parent, String name) async {
    final err = validateName(name, fat: Volumes.of(parent).isSd);
    if (err != null) throw FileSystemException(err);
    final path = p.join(parent, name.trim());
    if (await FileSystemEntity.type(path) != FileSystemEntityType.notFound) {
      throw const FileSystemException('Ya existe un elemento con ese nombre');
    }
    await Directory(path).create();
    return path;
  }

  static Future<String> renameDir(String path, String newName) async {
    final err = validateName(newName, fat: Volumes.of(path).isSd);
    if (err != null) throw FileSystemException(err);
    final target = p.join(p.dirname(path), newName.trim());
    if (target == path) return path;
    if (await FileSystemEntity.type(target) != FileSystemEntityType.notFound) {
      throw const FileSystemException('Ya existe un elemento con ese nombre');
    }
    await Directory(path).rename(target);
    return target;
  }

  /// null = no se pudo leer la carpeta.
  static Future<bool?> isEmptyDir(String path) async {
    try {
      await for (final _ in Directory(path).list(followLinks: false)) {
        return false;
      }
    } catch (_) {
      return null;
    }
    return true;
  }

  /// Libros de una carpeta (y opcionalmente de sus subcarpetas).
  static Future<List<String>> collectBooks(String dir, {bool recursive = false}) async {
    final out = <String>[];
    final queue = <String>[dir];
    while (queue.isNotEmpty && out.length < 3000) {
      final d = queue.removeAt(0);
      try {
        await for (final e in Directory(d).list(followLinks: false)) {
          final name = p.basename(e.path);
          if (name.startsWith('.')) continue;
          if (e is Directory) {
            if (recursive && name != 'Android') queue.add(e.path);
          } else if (e is File && bookExtensions.contains(p.extension(name).toLowerCase())) {
            out.add(e.path);
          }
        }
      } catch (_) {}
    }
    out.sort(naturalCompare);
    return out;
  }

  static Future<void> deleteDir(String path) => Directory(path).delete(recursive: true);

  static Future<String> _unique(String target) async {
    if (!await File(target).exists()) return target;
    final dir = p.dirname(target);
    final base = p.basenameWithoutExtension(target);
    final ext = p.extension(target);
    var i = 1;
    while (await File(p.join(dir, '$base ($i)$ext')).exists()) {
      i++;
    }
    return p.join(dir, '$base ($i)$ext');
  }

  static Future<String> move(String path, String destDir) async {
    if (p.equals(p.dirname(path), destDir)) {
      throw const FileSystemException('El libro ya está en esa carpeta');
    }
    final target = await _unique(p.join(destDir, p.basename(path)));
    final f = File(path);
    try {
      await f.rename(target);
    } on FileSystemException {
      await f.copy(target);
      await f.delete();
    }
    return target;
  }

  static Future<void> delete(String path) => File(path).delete();
}
