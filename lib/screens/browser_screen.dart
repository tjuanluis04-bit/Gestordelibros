import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../services/backup.dart';
import '../services/file_ops.dart';
import '../services/fs_rules.dart';
import '../services/rename_batch.dart';
import '../services/shortcuts.dart';
import '../services/volumes.dart';
import '../widgets/book_actions.dart';
import '../widgets/category_sheet.dart';
import 'auto_rename_screen.dart';
import 'backup_screen.dart';
import 'reader_screen.dart';

Color extColor(String ext) {
  switch (ext) {
    case '.pdf':
      return const Color(0xFFE5484D);
    case '.epub':
      return const Color(0xFF30A46C);
    case '.docx':
      return const Color(0xFF3E63DD);
    default:
      return const Color(0xFF8B8D98);
  }
}

class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key});

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> with WidgetsBindingObserver {
  bool _sdTab = false;
  String _dir = Volumes.internalRoot;
  bool? _access;
  bool _loading = false;
  String? _error;
  List<Entry> _entries = [];
  SortMode _sort = SortMode.name;
  bool _searching = false;
  final _query = TextEditingController();
  int _token = 0;
  List<String> _shortcuts = [];
  final Set<String> _selected = {};
  bool get _selecting => _selected.isNotEmpty;

  String? get _root => _sdTab ? Volumes.sd?.root : Volumes.internalRoot;
  bool get _atRoot => _root == null || p.equals(_dir, _root!);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkAccess();
    _loadShortcuts();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _query.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _access != true) _checkAccess();
  }

  Future<void> _loadShortcuts() async {
    final l = await ShortcutStore.load();
    if (mounted) setState(() => _shortcuts = l);
  }

  Future<void> _checkAccess() async {
    final ok = await Permission.manageExternalStorage.isGranted || await Permission.storage.isGranted;
    if (!mounted) return;
    setState(() => _access = ok);
    if (ok) {
      _load();
      _offerRestore();
    }
  }

  Future<void> _requestAccess() async {
    var st = await Permission.manageExternalStorage.request();
    if (!st.isGranted) st = await Permission.storage.request();
    await _checkAccess();
  }

  Future<void> _load() async {
    final token = ++_token;
    if (_root == null) {
      setState(() {
        _entries = [];
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await FileOps.list(_dir, _sort);
      if (!mounted || token != _token) return;
      setState(() {
        _entries = r;
        _loading = false;
      });
      _computeCounts(token, r.where((e) => e.isDir).toList());
      FsRules.probe(_dir);
    } catch (e) {
      if (!mounted || token != _token) return;
      setState(() {
        _entries = [];
        _loading = false;
        _error = errorText(e);
      });
    }
  }

  /// Cuenta libros (directos y en subcarpetas) poco a poco, sin bloquear la lista.
  Future<void> _computeCounts(int token, List<Entry> dirs) async {
    const batch = 3;
    for (var i = 0; i < dirs.length; i += batch) {
      if (token != _token || !mounted) return;
      final chunk = dirs.skip(i).take(batch).toList();
      await Future.wait(chunk.map((d) async {
        final isAndroidDir = d.name == 'Android' && _root != null && p.equals(p.dirname(d.path), _root!);
        final c = isAndroidDir ? Counts(0, 0) : await FileOps.countTree(d.path);
        d.direct = c.direct;
        d.nested = c.nested;
        d.counted = true;
      }));
      if (token != _token || !mounted) return;
      setState(() {});
    }
  }

  void _goTo(String dir) {
    final sd = Volumes.of(dir).isSd;
    _query.clear();
    setState(() {
      _sdTab = sd;
      _dir = dir;
      _searching = false;
      _selected.clear();
    });
    _load();
  }

  void _switchTab(bool sd) {
    if (sd == _sdTab) return;
    setState(() {
      _sdTab = sd;
      _dir = (sd ? Volumes.sd?.root : null) ?? Volumes.internalRoot;
      _query.clear();
      _searching = false;
      _selected.clear();
    });
    _load();
  }

  Future<void> _redetectSd() async {
    await Volumes.init();
    if (!mounted) return;
    setState(() {});
    final sd = Volumes.sd;
    if (sd != null) {
      _dir = sd.root;
      _load();
    }
  }

  void _up() {
    if (!_atRoot) _goTo(p.dirname(_dir));
  }

  List<Entry> get _visible {
    final q = _query.text.trim().toLowerCase();
    if (q.isEmpty) return _entries;
    return _entries.where((e) => e.name.toLowerCase().contains(q)).toList();
  }

  Future<void> _open(Entry e) async {
    if (e.isDir) return _goTo(e.path);
    if (_selecting) return _toggle(e.path);
    final files = _visible.where((x) => !x.isDir).map((x) => x.path).toList();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ReaderScreen(paths: files, index: files.indexOf(e.path))),
    );
    if (mounted) _load();
  }

  Future<void> _onAction(String action, Entry e) async {
    switch (action) {
      case 'rename':
        if (await renameBook(context, e.path) != null) _load();
      case 'move':
        if (await moveBook(context, e.path) != null) _load();
      case 'delete':
        if (await deleteBook(context, e.path)) _load();
      case 'auto':
        await _autoRename([e.path]);
    }
  }

  // ── selección y renombrado automático ──
  void _toggle(String path) {
    setState(() {
      if (!_selected.remove(path)) _selected.add(path);
    });
  }

  Future<void> _autoRename(List<String> paths) async {
    if (paths.isEmpty) {
      showSnack(context, 'No hay libros para renombrar');
      return;
    }
    await Navigator.push(context, MaterialPageRoute(builder: (_) => AutoRenameScreen(paths: paths)));
    if (!mounted) return;
    setState(_selected.clear);
    _load();
  }

  Future<void> _autoRenameFolder(String dir) async {
    final recursive = await showDialog<bool>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Renombrar automático'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, false),
            child: const ListTile(leading: Icon(Icons.folder_rounded), title: Text('Solo esta carpeta')),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, true),
            child: const ListTile(leading: Icon(Icons.account_tree_rounded), title: Text('Incluir subcarpetas')),
          ),
        ],
      ),
    );
    if (recursive == null || !mounted) return;
    final files = await FileOps.collectBooks(dir, recursive: recursive);
    if (!mounted) return;
    await _autoRename(files);
  }

  Future<void> _moveSelected() async {
    await moveBooks(context, _selected.toList());
    if (!mounted) return;
    setState(_selected.clear);
    _load();
  }

  Future<void> _deleteSelected() async {
    await deleteBooks(context, _selected.toList());
    if (!mounted) return;
    setState(_selected.clear);
    _load();
  }

  Future<void> _openBackup() async {
    final restored = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const BackupScreen()));
    if (restored == true && mounted) {
      await _loadShortcuts();
      _load();
    }
  }

  /// Tras reinstalar, ofrece recuperar la copia automática.
  Future<void> _offerRestore() async {
    try {
      final b = await Backup.pendingRestore();
      if (b == null || !mounted) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Hay una copia de seguridad'),
          content: Text('Del ${formatDate(b.date)}: ${b.categories} categorías y ${b.shortcuts} atajos. ¿La restauro?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restaurar')),
          ],
        ),
      );
      if (yes == true) {
        await Backup.restore(b.path, merge: true);
        await _loadShortcuts();
        if (mounted) showSnack(context, 'Copia restaurada');
      } else if (yes == false) {
        await Backup.markChecked();
      }
    } catch (_) {}
  }

  Future<void> _undoAutoRename() async {
    final n = await RenameHistory.undo();
    if (!mounted) return;
    showSnack(context, n == 0 ? 'No hay renombrados que deshacer' : 'Se restauraron $n nombres');
    _load();
  }

  // ── carpetas ──
  Future<void> _newFolder() async {
    if (await createFolder(context, _dir) != null) _load();
  }

  Future<void> _folderMenu(Entry e) async {
    final isShortcut = _shortcuts.any((s) => p.equals(s, e.path));
    final cs = Theme.of(context).colorScheme;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.folder_rounded, color: cs.primary),
              title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const Divider(height: 1),
            ListTile(
                leading: const Icon(Icons.auto_fix_high_rounded),
                title: const Text('Renombrar automático su contenido'),
                onTap: () => Navigator.pop(ctx, 'auto')),
            ListTile(
                leading: const Icon(Icons.label_outline_rounded),
                title: const Text('Categorizar'),
                onTap: () => Navigator.pop(ctx, 'cat')),
            ListTile(
                leading: Icon(isShortcut ? Icons.bookmark_remove_outlined : Icons.bolt_rounded),
                title: Text(isShortcut ? 'Quitar de atajos' : 'Añadir a atajos'),
                onTap: () => Navigator.pop(ctx, 'shortcut')),
            ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Renombrar'),
                onTap: () => Navigator.pop(ctx, 'rename')),
            ListTile(
                leading: Icon(Icons.delete_outline_rounded, color: cs.error),
                title: Text('Eliminar', style: TextStyle(color: cs.error)),
                onTap: () => Navigator.pop(ctx, 'delete')),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'auto':
        await _autoRenameFolder(e.path);
      case 'cat':
        await showCategorizeSheet(context, e.path);
      case 'shortcut':
        if (isShortcut) {
          await ShortcutStore.remove(e.path);
        } else {
          await ShortcutStore.add(e.path);
        }
        await _loadShortcuts();
      case 'rename':
        if (await renameFolder(context, e.path) != null) {
          await _loadShortcuts();
          _load();
        }
      case 'delete':
        if (await deleteFolder(context, e.path)) {
          await _loadShortcuts();
          _load();
        }
    }
  }

  Future<void> _addShortcut(String path) async {
    await ShortcutStore.add(path);
    await _loadShortcuts();
  }

  Future<void> _removeShortcut(String path) async {
    await ShortcutStore.remove(path);
    await _loadShortcuts();
  }

  // ── UI ──
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: _atRoot && !_searching && !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selecting) {
          setState(_selected.clear);
        } else if (_searching) {
          _query.clear();
          setState(() => _searching = false);
        } else {
          _up();
        }
      },
      child: Scaffold(
        appBar: _selecting ? _selectionBar() : _normalBar(),
        bottomNavigationBar: _selecting ? _selectionActions() : null,
        floatingActionButton: (_access == true && _root != null && !_selecting)
            ? FloatingActionButton(
                onPressed: _newFolder,
                tooltip: 'Nueva carpeta',
                child: const Icon(Icons.create_new_folder_rounded),
              )
            : null,
        body: _body(cs),
      ),
    );
  }

  PreferredSizeWidget _normalBar() {
    return AppBar(
      title: _searching
          ? TextField(
              controller: _query,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(hintText: 'Buscar en esta carpeta…', border: InputBorder.none),
            )
          : Text(_atRoot ? 'Mis libros' : p.basename(_dir), overflow: TextOverflow.ellipsis),
      leading: !_atRoot && !_searching
          ? IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: _up)
          : null,
      actions: [
        IconButton(
          icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded),
          tooltip: 'Buscar',
          onPressed: () {
            _query.clear();
            setState(() => _searching = !_searching);
          },
        ),
        if (_access == true && _root != null)
          IconButton(
            icon: const Icon(Icons.auto_fix_high_rounded),
            tooltip: 'Renombrar automático la carpeta',
            onPressed: () => _autoRenameFolder(_dir),
          ),
        PopupMenuButton<String>(
          onSelected: (v) {
            if (v == 'undo') {
              _undoAutoRename();
              return;
            }
            if (v == 'backup') {
              _openBackup();
              return;
            }
            _sort = SortMode.values.byName(v);
            _load();
          },
          itemBuilder: (_) => [
            CheckedPopupMenuItem(value: 'name', checked: _sort == SortMode.name, child: const Text('Por nombre')),
            CheckedPopupMenuItem(value: 'date', checked: _sort == SortMode.date, child: const Text('Más recientes')),
            CheckedPopupMenuItem(value: 'size', checked: _sort == SortMode.size, child: const Text('Por tamaño')),
            const PopupMenuDivider(),
            const PopupMenuItem(value: 'undo', child: Text('Deshacer renombrado automático')),
            const PopupMenuItem(value: 'backup', child: Text('Copia de seguridad')),
          ],
        ),
      ],
    );
  }

  PreferredSizeWidget _selectionBar() {
    return AppBar(
      leading: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(_selected.clear)),
      title: Text('${_selected.length} seleccionados'),
      actions: [
        IconButton(
          icon: const Icon(Icons.select_all_rounded),
          tooltip: 'Seleccionar todos',
          onPressed: () => setState(() => _selected.addAll(_visible.where((e) => !e.isDir).map((e) => e.path))),
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _selectionActions() {
    final cs = Theme.of(context).colorScheme;
    Widget action(IconData icon, String label, VoidCallback onTap, {Color? color}) => Expanded(
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color ?? cs.primary),
                  const SizedBox(height: 4),
                  Text(label, style: TextStyle(color: color)),
                ],
              ),
            ),
          ),
        );
    return Material(
      color: cs.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            action(Icons.auto_fix_high_rounded, 'Renombrar', () => _autoRename(_selected.toList())),
            action(Icons.drive_file_move_rounded, 'Mover', _moveSelected),
            action(Icons.delete_outline_rounded, 'Eliminar', _deleteSelected, color: cs.error),
          ],
        ),
      ),
    );
  }

  Widget _body(ColorScheme cs) {
    if (_access == null) return const Center(child: CircularProgressIndicator());
    if (_access == false) return _permissionView(cs);
    return Column(
      children: [
        _tabs(),
        if (_root != null) ...[
          _breadcrumb(cs),
          _shortcutsRow(),
        ],
        Expanded(child: _root == null ? _noSdView(cs) : _list(cs)),
      ],
    );
  }

  Widget _tabs() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, icon: Icon(Icons.smartphone_rounded), label: Text('Interno')),
            ButtonSegment(value: true, icon: Icon(Icons.sd_card_rounded), label: Text('Tarjeta SD')),
          ],
          selected: {_sdTab},
          onSelectionChanged: (s) => _switchTab(s.first),
        ),
      ),
    );
  }

  Widget _noSdView(ColorScheme cs) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sd_card_alert_outlined, size: 64, color: cs.outline),
            const SizedBox(height: 12),
            Text('No se detectó una tarjeta SD', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text('Inserta o monta la tarjeta y vuelve a buscar.',
                textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: _redetectSd,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Buscar de nuevo'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _permissionView(ColorScheme cs) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_special_rounded, size: 72, color: cs.primary),
            const SizedBox(height: 20),
            Text('Necesito acceso a tus archivos', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'Para listar, renombrar, mover y borrar tus libros activa “Acceso a todos los archivos”.',
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _requestAccess,
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('Conceder acceso'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _breadcrumb(ColorScheme cs) {
    final root = _root!;
    final rel = p.equals(_dir, root) ? <String>[] : p.split(p.relative(_dir, from: root));
    final label = _sdTab ? 'Tarjeta SD' : 'Almacenamiento';
    Widget chip(String text, VoidCallback onTap, {bool last = false, IconData? icon}) => Padding(
          padding: const EdgeInsets.only(right: 4),
          child: ActionChip(
            avatar: icon != null ? Icon(icon, size: 16) : null,
            label: Text(text),
            onPressed: last ? null : onTap,
            side: BorderSide.none,
            backgroundColor: last ? cs.primaryContainer : cs.surfaceContainerHigh,
          ),
        );
    return SizedBox(
      height: 48,
      child: LayoutBuilder(
        builder: (_, c) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: c.maxWidth - 24),
            child: Row(
              children: [
                chip(label, () => _goTo(root),
                    last: rel.isEmpty, icon: _sdTab ? Icons.sd_card_rounded : Icons.smartphone_rounded),
                for (var i = 0; i < rel.length; i++) ...[
                  Icon(Icons.chevron_right_rounded, size: 18, color: cs.onSurfaceVariant),
                  chip(
                    rel[i],
                    () => _goTo(p.joinAll([root, ...rel.sublist(0, i + 1)])),
                    last: i == rel.length - 1,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _shortcutsRow() {
    const names = ['Download', 'Documents', 'Books', 'Documentos'];
    final defaults = [
      for (final n in names)
        if (Directory(p.join(Volumes.internalRoot, n)).existsSync()) p.join(Volumes.internalRoot, n),
    ];
    final custom = _shortcuts.where((s) => !defaults.contains(s) && Directory(s).existsSync()).toList();
    final canAdd = !_atRoot && !defaults.contains(_dir) && !custom.contains(_dir);
    if (defaults.isEmpty && custom.isEmpty && !canAdd) return const SizedBox.shrink();
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final d in defaults)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                avatar: const Icon(Icons.bolt_rounded, size: 16),
                label: Text(p.basename(d)),
                onPressed: () => _goTo(d),
              ),
            ),
          for (final d in custom)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: InputChip(
                avatar: const Icon(Icons.star_rounded, size: 16),
                label: Text(p.basename(d)),
                onPressed: () => _goTo(d),
                onDeleted: () => _removeShortcut(d),
                deleteIconColor: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          if (canAdd)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                avatar: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Atajo aquí'),
                onPressed: () => _addShortcut(_dir),
              ),
            ),
        ],
      ),
    );
  }

  Widget _list(ColorScheme cs) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final items = _visible;
    if (_error != null || items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            const SizedBox(height: 80),
            Icon(_error != null ? Icons.error_outline_rounded : Icons.auto_stories_outlined,
                size: 64, color: cs.outline),
            const SizedBox(height: 12),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  _error ?? (_query.text.isNotEmpty ? 'Sin resultados' : 'No hay libros ni carpetas aquí'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final folders = items.where((e) => e.isDir).length;
    final books = items.length - folders;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 88),
        itemCount: items.length + 1,
        itemBuilder: (_, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Text(
                '$books libros · $folders carpetas${books > 0 && !_selecting ? ' · mantén presionado un libro para elegir varios' : ''}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            );
          }
          final e = items[i - 1];
          return _EntryTile(
            entry: e,
            onTap: () => _open(e),
            onLongPress: e.isDir ? () => _folderMenu(e) : () => _toggle(e.path),
            selecting: _selecting,
            selected: _selected.contains(e.path),
            onAction: (a) => _onAction(a, e),
          );
        },
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  final Entry entry;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final void Function(String) onAction;
  final bool selecting;
  final bool selected;
  const _EntryTile({
    required this.entry,
    required this.onTap,
    required this.onLongPress,
    required this.onAction,
    required this.selecting,
    required this.selected,
  });

  String _plural(int n) => '$n ${n == 1 ? 'libro' : 'libros'}';

  String _subtitle() {
    if (!entry.isDir) return '${formatSize(entry.size)} · ${formatDate(entry.modified)}';
    if (!entry.counted) return 'Carpeta';
    final d = entry.direct, n = entry.nested;
    if (d > 0 && n > 0) return '${_plural(d)} · $n en subcarpetas';
    if (d > 0) return _plural(d);
    if (n > 0) return '${_plural(n)} en subcarpetas';
    return 'Sin libros';
  }

  Widget _folderLeading(ColorScheme cs) {
    final total = entry.direct + entry.nested;
    final has = entry.counted && total > 0;
    final directHas = entry.counted && entry.direct > 0;
    final color = has ? cs.primary : cs.outline;
    return SizedBox(
      width: 46,
      height: 46,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withAlpha(has ? 44 : 24),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(has ? Icons.folder_rounded : Icons.folder_outlined, color: color),
          ),
          if (has)
            Positioned(
              right: -6,
              top: -6,
              child: Container(
                constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                padding: const EdgeInsets.symmetric(horizontal: 5),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: directHas ? cs.tertiary : cs.tertiaryContainer,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: cs.surfaceContainerLow, width: 2),
                ),
                child: Text(
                  total > 99 ? '99+' : '$total',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: directHas ? cs.onTertiary : cs.onTertiaryContainer,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = entry.isDir ? cs.primary : extColor(entry.ext);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: selected ? cs.primaryContainer : cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            child: Row(
              children: [
                entry.isDir
                    ? _folderLeading(cs)
                    : Container(
                        width: 46,
                        height: 46,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: color.withAlpha(36),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          entry.ext.substring(1).toUpperCase(),
                          style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 11),
                        ),
                      ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        _subtitle(),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (entry.isDir)
                  const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.chevron_right_rounded))
                else if (selecting)
                  Checkbox(value: selected, onChanged: (_) => onTap())
                else
                  PopupMenuButton<String>(
                    onSelected: onAction,
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                          value: 'auto',
                          child: ListTile(
                              leading: Icon(Icons.auto_fix_high_rounded), title: Text('Renombrar automático'))),
                      const PopupMenuItem(
                          value: 'rename',
                          child: ListTile(leading: Icon(Icons.edit_rounded), title: Text('Renombrar'))),
                      const PopupMenuItem(
                          value: 'move',
                          child: ListTile(leading: Icon(Icons.drive_file_move_rounded), title: Text('Mover'))),
                      PopupMenuItem(
                          value: 'delete',
                          child: ListTile(
                              leading: Icon(Icons.delete_rounded, color: cs.error),
                              title: Text('Eliminar', style: TextStyle(color: cs.error)))),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
