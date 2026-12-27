import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../services/categories.dart';
import '../services/file_ops.dart';
import '../services/volumes.dart';
import 'prompt_dialog.dart';

/// Devuelve la carpeta destino elegida, o null si se cancela.
Future<String?> showMoveSheet(BuildContext context, {required String filePath, String? label}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => MoveSheet(filePath: filePath, label: label),
  );
}

class _Sub {
  final String path;
  final bool hasSub;
  _Sub(this.path, this.hasSub);
}

class MoveSheet extends StatefulWidget {
  final String filePath;
  final String? label; // p. ej. "5 libros" al mover varios
  const MoveSheet({super.key, required this.filePath, this.label});

  @override
  State<MoveSheet> createState() => _MoveSheetState();
}

class _MoveSheetState extends State<MoveSheet> {
  List<Category> _cats = [];
  bool _ready = false;
  Category? _selCat; // null = "Todas"
  bool _inFolder = false; // navegando dentro de una carpeta de una categoría
  late Volume _vol;
  late String _root;
  late String _dir;
  String _savedDir = '';
  String _savedRoot = '';
  String? _notice;
  List<_Sub> _subs = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _vol = Volumes.of(widget.filePath);
    _root = _vol.root;
    _dir = p.isWithin(_root, widget.filePath) ? p.dirname(widget.filePath) : _root;
    CategoryStore.load().then((c) {
      if (mounted) {
        setState(() {
          _cats = c;
          _ready = true;
        });
      }
    });
    _loadSubs();
  }

  bool get _isBrowse => _inFolder || _selCat == null;

  Future<void> _persist() => CategoryStore.save(_cats);

  String _shown(String d) {
    final v = Volumes.of(d);
    return p.equals(d, v.root) ? v.name : '${v.isSd ? 'SD' : 'Interno'} › ${p.relative(d, from: v.root)}';
  }

  Future<void> _loadSubs() async {
    setState(() => _loading = true);
    try {
      final dirs = await FileOps.subdirs(_dir);
      final subs = await Future.wait(dirs.map((d) async => _Sub(d.path, await FileOps.hasSubdirs(d.path))));
      if (!mounted) return;
      setState(() {
        _subs = subs;
        _loading = false;
        _notice = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _subs = [];
        _loading = false;
        _notice = errorText(e);
      });
    }
  }

  void _enter(String path) {
    setState(() => _dir = path);
    _loadSubs();
  }

  void _back() {
    if (_inFolder && p.equals(_dir, _root)) {
      setState(() {
        _inFolder = false;
        _dir = _savedDir;
        _root = _savedRoot;
        _vol = Volumes.of(_root);
        _notice = null;
      });
    } else {
      _enter(p.dirname(_dir));
    }
  }

  bool get _canGoBack => _inFolder || (_selCat == null && !p.equals(_dir, _root));

  void _selectCat(Category? c) {
    setState(() {
      _selCat = c;
      _notice = null;
    });
    if (c == null) _loadSubs();
  }

  void _switchVolume(Volume v) {
    setState(() {
      _vol = v;
      _root = v.root;
      _dir = v.root;
    });
    _loadSubs();
  }

  /// Carpeta de una categoría: sin subcarpetas → mover directo; con subcarpetas → entrar.
  Future<void> _openFolder(String path) async {
    if (!await Directory(path).exists()) {
      if (mounted) setState(() => _notice = 'La carpeta ya no existe: ${p.basename(path)}');
      return;
    }
    final hasSub = await FileOps.hasSubdirs(path);
    if (!mounted) return;
    if (!hasSub) {
      Navigator.pop(context, path);
      return;
    }
    setState(() {
      _inFolder = true;
      _savedDir = _dir;
      _savedRoot = _root;
      _dir = path;
      _root = path;
      _notice = null;
    });
    _loadSubs();
  }

  void _tapSub(_Sub s) {
    if (s.hasSub) {
      _enter(s.path);
    } else {
      Navigator.pop(context, s.path);
    }
  }

  Future<void> _newFolderHere() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => PromptDialog(
        title: 'Nueva carpeta',
        label: 'Nombre',
        action: 'Crear y mover',
        fileName: true,
        fat: Volumes.of(_dir).isSd,
      ),
    );
    if (name == null || !mounted) return;
    try {
      final path = await FileOps.createDir(_dir, name);
      if (mounted) Navigator.pop(context, path);
    } catch (e) {
      if (mounted) setState(() => _notice = errorText(e));
    }
  }

  // ── categorías ──
  void _reorderCats(int o, int n) {
    if (n > o) n -= 1;
    setState(() {
      final c = _cats.removeAt(o);
      _cats.insert(n, c);
    });
    _persist();
  }

  void _reorderFolders(Category c, int o, int n) {
    if (n > o) n -= 1;
    setState(() {
      final f = c.folders.removeAt(o);
      c.folders.insert(n, f);
    });
    _persist();
  }

  Future<void> _renameCategory(Category c) async {
    final n = await showDialog<String>(
      context: context,
      builder: (_) => PromptDialog(title: 'Renombrar categoría', label: 'Nombre', action: 'Guardar', initial: c.name),
    );
    if (n == null || !mounted) return;
    setState(() => c.name = n);
    await _persist();
  }

  Future<void> _deleteCategory(Category c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Eliminar “${c.name}”?'),
        content: const Text('Solo se elimina la categoría; las carpetas no se tocan.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Eliminar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _cats.remove(c);
      _selCat = null;
    });
    await _persist();
    _loadSubs();
  }

  Future<void> _removeFolder(Category c, String f) async {
    setState(() => c.folders.remove(f));
    await _persist();
  }

  // ── UI ──
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: MediaQuery.of(context).size.height * .85,
      child: Column(
        children: [
          _header(cs),
          if (!_inFolder) _strip(cs),
          const Divider(height: 1),
          Expanded(
            child: !_ready ? const Center(child: CircularProgressIndicator()) : (_isBrowse ? _browseBody(cs) : _categoryBody(cs)),
          ),
          if (_isBrowse) ...[const Divider(height: 1), _footer()],
        ],
      ),
    );
  }

  Widget _header(ColorScheme cs) {
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(_canGoBack ? 8 : 24, 0, 16, 8),
      child: Row(
        children: [
          if (_canGoBack) IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: _back),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.label == null ? 'Mover a…' : 'Mover ${widget.label} a…', style: tt.titleLarge),
                Text(
                  _isBrowse ? _shown(_dir) : (widget.label ?? p.basenameWithoutExtension(widget.filePath)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _strip(ColorScheme cs) {
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 6),
            child: ChoiceChip(
              label: const Text('Todas'),
              selected: _selCat == null,
              onSelected: (_) => _selectCat(null),
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: _cats.length,
              onReorder: _reorderCats,
              proxyDecorator: (child, _, __) => Material(color: Colors.transparent, child: child),
              itemBuilder: (_, i) {
                final c = _cats[i];
                return Padding(
                  key: ObjectKey(c),
                  padding: const EdgeInsets.only(right: 6),
                  child: Center(
                    child: ChoiceChip(
                      label: Text(c.name),
                      selected: identical(_selCat, c),
                      onSelected: (_) => _selectCat(c),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _banner(ColorScheme cs) => Container(
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(12)),
        child: Text(_notice!, style: TextStyle(color: cs.onErrorContainer)),
      );

  Widget _categoryBody(ColorScheme cs) {
    final c = _selCat!;
    final tt = Theme.of(context).textTheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
          child: Row(
            children: [
              Icon(Icons.label_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(c.name, style: tt.titleSmall)),
              Text('Mantén presionado para ordenar', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              PopupMenuButton<String>(
                onSelected: (a) => a == 'rename' ? _renameCategory(c) : _deleteCategory(c),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                      value: 'rename',
                      child: ListTile(leading: Icon(Icons.edit_rounded), title: Text('Renombrar categoría'))),
                  PopupMenuItem(
                      value: 'delete',
                      child: ListTile(
                          leading: Icon(Icons.delete_outline_rounded, color: cs.error),
                          title: Text('Eliminar categoría', style: TextStyle(color: cs.error)))),
                ],
              ),
            ],
          ),
        ),
        if (_notice != null) _banner(cs),
        Expanded(
          child: c.folders.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      'Esta categoría no tiene carpetas. En la lista de carpetas, mantén presionada una y elige “Categorizar”.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                )
              : ReorderableListView.builder(
                  itemCount: c.folders.length,
                  onReorder: (o, n) => _reorderFolders(c, o, n),
                  itemBuilder: (_, i) {
                    final f = c.folders[i];
                    final exists = Directory(f).existsSync();
                    return ListTile(
                      key: ValueKey(f),
                      leading: Icon(Icons.folder_rounded, color: exists ? cs.primary : cs.outline),
                      title: Text(p.basename(f), maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        exists ? _shown(p.dirname(f)) : 'La carpeta ya no existe',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: exists ? cs.onSurfaceVariant : cs.error),
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.close_rounded),
                        tooltip: 'Quitar de la categoría',
                        onPressed: () => _removeFolder(c, f),
                      ),
                      onTap: () => _openFolder(f),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _browseBody(ColorScheme cs) {
    final showVolumes = !_inFolder && Volumes.all.length > 1;
    return _loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            children: [
              if (showVolumes)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final v in Volumes.all)
                        ChoiceChip(
                          avatar: Icon(v.isSd ? Icons.sd_card_rounded : Icons.smartphone_rounded, size: 18),
                          label: Text(v.isSd ? 'Tarjeta SD' : 'Interno'),
                          selected: v.root == _vol.root,
                          onSelected: (_) => _switchVolume(v),
                        ),
                    ],
                  ),
                ),
              if (_notice != null) _banner(cs),
              if (_subs.isEmpty && _notice == null)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: Text('Esta carpeta no tiene subcarpetas', style: TextStyle(color: cs.onSurfaceVariant)),
                  ),
                ),
              for (final s in _subs)
                ListTile(
                  leading: Icon(Icons.folder_rounded, color: cs.primary),
                  title: Text(p.basename(s.path), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: s.hasSub ? null : const Text('Sin subcarpetas · mover aquí directamente'),
                  trailing: s.hasSub
                      ? const Icon(Icons.chevron_right_rounded)
                      : Icon(Icons.drive_file_move_rounded, color: cs.primary),
                  onTap: () => _tapSub(s),
                ),
            ],
          );
  }

  Widget _footer() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 16, 12),
      child: Row(
        children: [
          TextButton.icon(
            onPressed: _newFolderHere,
            icon: const Icon(Icons.create_new_folder_outlined),
            label: const Text('Nueva'),
          ),
          const Spacer(),
          FilledButton(onPressed: () => Navigator.pop(context, _dir), child: const Text('Mover aquí')),
        ],
      ),
    );
  }
}
