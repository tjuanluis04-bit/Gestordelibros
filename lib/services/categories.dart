import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'backup.dart';

class Category {
  String name;
  List<String> folders;

  Category(this.name, [List<String>? folders]) : folders = folders ?? [];

  Map<String, dynamic> toJson() => {'name': name, 'folders': folders};

  factory Category.fromJson(Map<String, dynamic> j) =>
      Category(j['name'] as String, (j['folders'] as List).cast<String>().toList());
}

class CategoryStore {
  static const _key = 'move_categories_v1';

  static Future<List<Category>> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw == null) return [];
      return (jsonDecode(raw) as List)
          .map((e) => Category.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<Category> cats) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_key, jsonEncode(cats.map((c) => c.toJson()).toList()));
    Backup.autoSave();
  }

  /// Actualiza las rutas cuando una carpeta se renombra.
  static Future<void> replacePath(String oldP, String newP) async {
    final cats = await load();
    var changed = false;
    for (final c in cats) {
      for (var i = 0; i < c.folders.length; i++) {
        final f = c.folders[i];
        if (p.equals(f, oldP)) {
          c.folders[i] = newP;
          changed = true;
        } else if (p.isWithin(oldP, f)) {
          c.folders[i] = p.join(newP, p.relative(f, from: oldP));
          changed = true;
        }
      }
    }
    if (changed) await save(cats);
  }

  /// Quita las rutas cuando una carpeta se elimina.
  static Future<void> removePath(String path) async {
    final cats = await load();
    for (final c in cats) {
      c.folders.removeWhere((f) => p.equals(f, path) || p.isWithin(path, f));
    }
    await save(cats);
  }
}
