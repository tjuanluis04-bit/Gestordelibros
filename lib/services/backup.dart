import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'volumes.dart';

class BackupFile {
  final String path;
  final DateTime date;
  final int categories, shortcuts, bookmarks;
  const BackupFile(this.path, this.date, this.categories, this.shortcuts, this.bookmarks);
}

/// Copias de categorías, atajos, marcadores y velocidad del PDF.
/// Se guardan en Documentos/GestorDeLibros, que sobrevive a la desinstalación.
class Backup {
  static const _catKey = 'move_categories_v1';
  static const _shortKey = 'folder_shortcuts_v1';
  static const _markPrefix = 'epub_marks_';
  static const _checkedKey = 'backup_checked';
  static const autoName = 'gestor_respaldo_auto.json';

  static String get folder => p.join(Volumes.internalRoot, 'Documents', 'GestorDeLibros');

  static Future<void> _queue = Future.value();

  /// Actualiza la copia automática tras cada cambio (en orden, sin solaparse).
  static Future<void> autoSave() => _queue = _queue.then((_) => _autoSaveNow());

  static Future<void> _autoSaveNow() async {
    try {
      final sp = await SharedPreferences.getInstance();
      if (!(sp.getBool(_checkedKey) ?? false)) return;
      final data = await _snapshot();
      if (_isEmpty(data) && !await File(p.join(folder, autoName)).exists()) return;
      await _write(autoName, data);
    } catch (_) {}
  }

  static Future<String> createNow() async => _write('gestor_respaldo_${_stamp(DateTime.now())}.json', await _snapshot());

  /// Tras reinstalar: la copia automática que conviene ofrecer, o null.
  static Future<BackupFile?> pendingRestore() async {
    final sp = await SharedPreferences.getInstance();
    if (sp.getBool(_checkedKey) ?? false) return null;
    if (_isEmpty(await _snapshot())) {
      final auto = await describe(p.join(folder, autoName));
      if (auto != null && auto.categories + auto.shortcuts + auto.bookmarks > 0) return auto;
    }
    await markChecked();
    return null;
  }

  static Future<void> markChecked() async {
    // conservar la copia anterior antes de empezar a sobrescribirla
    final auto = File(p.join(folder, autoName));
    try {
      if (await auto.exists()) {
        await auto.copy(p.join(folder, 'gestor_respaldo_anterior_${_stamp(DateTime.now())}.json'));
      }
    } catch (_) {}
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_checkedKey, true);
    await autoSave();
  }

  static Future<BackupFile?> describe(String path) async {
    try {
      final data = jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
      if (data['app'] != 'gestor_libros') return null;
      final date = DateTime.tryParse(data['date'] as String? ?? '') ?? await File(path).lastModified();
      return BackupFile(path, date, (data['categories'] as List).length, (data['shortcuts'] as List).length,
          (data['bookmarks'] as Map).length);
    } catch (_) {
      return null;
    }
  }

  /// Copias encontradas en Documentos/GestorDeLibros y en Descargas.
  static Future<List<BackupFile>> list() async {
    final dirs = <String>{folder};
    for (final v in Volumes.all) {
      dirs.add(p.join(v.root, 'Download'));
      dirs.add(p.join(v.root, 'Documents', 'GestorDeLibros'));
    }
    final out = <BackupFile>[];
    for (final d in dirs) {
      try {
        await for (final e in Directory(d).list(followLinks: false)) {
          final name = p.basename(e.path);
          if (e is File && name.startsWith('gestor_respaldo') && name.endsWith('.json')) {
            final b = await describe(e.path);
            if (b != null) out.add(b);
          }
        }
      } catch (_) {}
    }
    out.sort((a, b) => b.date.compareTo(a.date));
    return out;
  }

  static Future<void> restore(String path, {required bool merge}) async {
    final data = jsonDecode(await File(path).readAsString()) as Map<String, dynamic>;
    if (data['app'] != 'gestor_libros') throw const FormatException('No es una copia de esta app');
    final sp = await SharedPreferences.getInstance();
    final current = await _snapshot();

    final cats = <Map<String, dynamic>>[
      if (merge) for (final c in current['categories'] as List) Map<String, dynamic>.from(c as Map),
    ];
    for (final inc in data['categories'] as List) {
      final m = Map<String, dynamic>.from(inc as Map);
      final i = cats.indexWhere((c) => c['name'] == m['name']);
      if (i < 0) {
        cats.add(m);
      } else {
        cats[i]['folders'] = <String>{
          ...(cats[i]['folders'] as List).cast<String>(),
          ...(m['folders'] as List).cast<String>(),
        }.toList();
      }
    }
    await sp.setString(_catKey, jsonEncode(cats));

    final shortcuts = <String>{
      if (merge) ...(current['shortcuts'] as List).cast<String>(),
      ...(data['shortcuts'] as List).cast<String>(),
    };
    await sp.setString(_shortKey, jsonEncode(shortcuts.toList()));

    if (!merge) {
      for (final k in sp.getKeys().where((k) => k.startsWith(_markPrefix)).toList()) {
        await sp.remove(k);
      }
    }
    for (final e in (data['bookmarks'] as Map).entries) {
      final key = e.key as String;
      var marks = _decodeList(e.value as String);
      if (merge) {
        final mine = _decodeList(sp.getString(key));
        final items = mine.map((m) => (m as Map)['item']).toSet();
        marks = [...mine, ...marks.where((m) => !items.contains((m as Map)['item']))]
          ..sort((a, b) => ((a as Map)['item'] as int).compareTo((b as Map)['item'] as int));
      }
      await sp.setString(key, jsonEncode(marks));
    }

    final speed = (data['settings'] as Map?)?['pdf_speed'];
    if (speed is int && (!merge || sp.getInt('pdf_speed') == null)) await sp.setInt('pdf_speed', speed);
    await sp.setBool(_checkedKey, true);
    await autoSave();
  }

  static Future<Map<String, dynamic>> _snapshot() async {
    final sp = await SharedPreferences.getInstance();
    final marks = <String, String>{};
    for (final k in sp.getKeys()) {
      if (k.startsWith(_markPrefix)) {
        final v = sp.getString(k);
        if (v != null && v != '[]') marks[k] = v;
      }
    }
    final speed = sp.getInt('pdf_speed');
    return {
      'app': 'gestor_libros',
      'version': 1,
      'date': DateTime.now().toIso8601String(),
      'categories': _decodeList(sp.getString(_catKey)),
      'shortcuts': _decodeList(sp.getString(_shortKey)),
      'bookmarks': marks,
      'settings': {if (speed != null) 'pdf_speed': speed},
    };
  }

  static bool _isEmpty(Map<String, dynamic> d) =>
      (d['categories'] as List).isEmpty && (d['shortcuts'] as List).isEmpty && (d['bookmarks'] as Map).isEmpty;

  static List<dynamic> _decodeList(String? raw) {
    if (raw == null) return [];
    try {
      return jsonDecode(raw) as List;
    } catch (_) {
      return [];
    }
  }

  static Future<String> _write(String name, Map<String, dynamic> data) async {
    await Directory(folder).create(recursive: true);
    final path = p.join(folder, name);
    await File(path).writeAsString(const JsonEncoder.withIndent('  ').convert(data), flush: true);
    return path;
  }

  static String _stamp(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}${two(d.month)}${two(d.day)}_${two(d.hour)}${two(d.minute)}${two(d.second)}';
  }
}
