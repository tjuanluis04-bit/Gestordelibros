import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'backup.dart';

class ShortcutStore {
  static const _key = 'folder_shortcuts_v1';

  static Future<List<String>> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw == null) return [];
      return (jsonDecode(raw) as List).cast<String>().toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<String> l) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_key, jsonEncode(l));
    Backup.autoSave();
  }

  static Future<void> add(String path) async {
    final l = await load();
    if (!l.contains(path)) l.add(path);
    await save(l);
  }

  static Future<void> remove(String path) async {
    final l = await load();
    l.removeWhere((e) => p.equals(e, path) || p.isWithin(path, e));
    await save(l);
  }

  static Future<void> replacePath(String oldP, String newP) async {
    final l = await load();
    for (var i = 0; i < l.length; i++) {
      if (p.equals(l[i], oldP)) {
        l[i] = newP;
      } else if (p.isWithin(oldP, l[i])) {
        l[i] = p.join(newP, p.relative(l[i], from: oldP));
      }
    }
    await save(l);
  }
}
