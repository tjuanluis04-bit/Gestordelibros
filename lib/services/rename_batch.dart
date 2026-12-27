import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'file_ops.dart';

/// Renombra a [base] conservando la extensión; si ya existe añade (2), (3)…
Future<String> renameToBase(String path, String base) async {
  final dir = p.dirname(path);
  final ext = p.extension(path);
  final direct = p.join(dir, '$base$ext');
  if (direct == path) return path;
  if (direct.toLowerCase() == path.toLowerCase()) {
    await File(path).rename(direct);
    return direct;
  }
  var name = base;
  var i = 2;
  while (true) {
    final candidate = p.join(dir, '$name$ext');
    if (candidate == path) return path;
    if (await FileSystemEntity.type(candidate) == FileSystemEntityType.notFound) break;
    name = '$base ($i)';
    i++;
  }
  return FileOps.rename(path, name);
}

/// Guarda el último renombrado automático para poder deshacerlo.
class RenameHistory {
  static const _key = 'auto_rename_history_v1';

  static Future<List<List<String>>> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw == null) return [];
      return (jsonDecode(raw) as List).map((e) => (e as List).cast<String>().toList()).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<List<String>> pairs) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_key, jsonEncode(pairs));
  }

  /// Devuelve cuántos archivos recuperaron su nombre original.
  static Future<int> undo() async {
    final pairs = await load();
    var count = 0;
    for (final pair in pairs.reversed) {
      final from = pair[0], to = pair[1];
      try {
        if (await File(to).exists() && (from.toLowerCase() == to.toLowerCase() || !await File(from).exists())) {
          await File(to).rename(from);
          count++;
        }
      } catch (_) {}
    }
    await save([]);
    return count;
  }
}
