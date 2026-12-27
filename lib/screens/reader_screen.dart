import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../readers/docx_view.dart';
import '../readers/epub_view.dart';
import '../readers/text_view.dart';
import '../services/backup.dart';
import '../widgets/book_actions.dart';
import '../widgets/book_header.dart';
import 'auto_rename_screen.dart';

class ReaderScreen extends StatefulWidget {
  final List<String> paths;
  final int index;
  const ReaderScreen({super.key, required this.paths, required this.index});

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  late final List<String> _paths = List.of(widget.paths);
  late int _i = widget.index;
  double _font = 17;
  bool _busy = false;
  bool _hideViewer = false;

  // Velocidad (inercia) del scroll en PDF
  static const _frictions = [0.01, 0.05, 0.15, 0.3, 0.5];
  static const _speedLabels = ['Normal', 'Rápido', 'Muy rápido', 'Súper rápido', 'Máximo'];
  int _speed = 2;

  String get _path => _paths[_i];
  String get _ext => p.extension(_path).toLowerCase();

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final v = sp.getInt('pdf_speed');
      if (v != null && v >= 0 && v < _frictions.length && mounted) setState(() => _speed = v);
    } catch (_) {}
  }

  void _go(int d) {
    final n = _i + d;
    if (n < 0 || n >= _paths.length) return;
    setState(() => _i = n);
  }

  void _removeCurrent() {
    if (_paths.length == 1) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _paths.removeAt(_i);
      if (_i >= _paths.length) _i = _paths.length - 1;
    });
  }

  Future<void> _guard(Future<void> Function() task) async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    setState(() => _busy = true);
    try {
      await task();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Suelta el archivo (cierra el visor) antes de renombrar o mover.
  Future<void> _release() async {
    if (!mounted) return;
    setState(() => _hideViewer = true);
    await Future.delayed(const Duration(milliseconds: 200));
  }

  Future<void> _rename() => _guard(() async {
        final np = await renameBook(context, _path, beforeRename: _release);
        if (!mounted) return;
        setState(() {
          if (np != null) _paths[_i] = np;
          _hideViewer = false;
        });
      });

  Future<void> _move() => _guard(() async {
        final np = await moveBook(context, _path, beforeMove: _release);
        if (!mounted) return;
        if (np != null) {
          setState(() => _hideViewer = false);
          _removeCurrent();
        } else {
          setState(() => _hideViewer = false);
        }
      });

  Future<void> _autoRename() => _guard(() async {
        await _release();
        if (!mounted) return;
        final map = await Navigator.push<Map<String, String>>(
          context,
          MaterialPageRoute(builder: (_) => AutoRenameScreen(paths: [_path])),
        );
        if (!mounted) return;
        setState(() {
          final np = map?[_path];
          if (np != null) _paths[_i] = np;
          _hideViewer = false;
        });
      });

  Future<void> _delete() => _guard(() async {
        if (await deleteBook(context, _path) && mounted) _removeCurrent();
      });

  void _fontSheet() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Tamaño del texto', style: Theme.of(ctx).textTheme.titleMedium),
              Row(
                children: [
                  const Text('A', style: TextStyle(fontSize: 13)),
                  Expanded(
                    child: Slider(
                      value: _font,
                      min: 13,
                      max: 30,
                      divisions: 17,
                      label: _font.round().toString(),
                      onChanged: (v) {
                        setState(() => _font = v);
                        setSheet(() {});
                      },
                    ),
                  ),
                  const Text('A', style: TextStyle(fontSize: 26)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _speedSheet() {
    var tmp = _speed;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Velocidad del scroll en PDF', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(_speedLabels[tmp], style: Theme.of(ctx).textTheme.bodyMedium),
              Slider(
                value: tmp.toDouble(),
                min: 0,
                max: 4,
                divisions: 4,
                label: _speedLabels[tmp],
                onChanged: (v) => setSheet(() => tmp = v.round()),
                onChangeEnd: (v) async {
                  final n = v.round();
                  setState(() => _speed = n);
                  try {
                    final sp = await SharedPreferences.getInstance();
                    await sp.setInt('pdf_speed', n);
                    Backup.autoSave();
                  } catch (_) {}
                },
              ),
              Text('Más alto = el deslizamiento recorre más distancia.',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _book() {
    if (_hideViewer) return const Center(child: CircularProgressIndicator());
    switch (_ext) {
      case '.pdf':
        return PdfViewer.file(
          _path,
          key: ValueKey('$_path|$_speed'),
          params: PdfViewerParams(interactionEndFrictionCoefficient: _frictions[_speed]),
        );
      case '.epub':
        return EpubBookView(key: ValueKey(_path), path: _path, fontSize: _font);
      case '.docx':
        return DocxView(key: ValueKey(_path), path: _path, fontSize: _font);
      default:
        return TextBookView(key: ValueKey(_path), path: _path, fontSize: _font);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isPdf = _ext == '.pdf';
    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Column(
          children: [
            Material(
              color: cs.surfaceContainer,
              child: SizedBox(
                height: 64,
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: () => Navigator.maybePop(context),
                    ),
                    Expanded(
                      child: InkWell(
                        onTap: _busy ? null : _rename,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(p.basenameWithoutExtension(_path),
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleMedium),
                            Text('${_i + 1} de ${_paths.length} · ${_ext.isEmpty ? '' : _ext.substring(1).toUpperCase()}',
                                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                          ],
                        ),
                      ),
                    ),
                    if (isPdf)
                      IconButton(
                        icon: const Icon(Icons.info_outline_rounded),
                        tooltip: 'Título y autor',
                        onPressed: () => showBookInfoSheet(context, _path),
                      )
                    else
                      IconButton(icon: const Icon(Icons.text_fields_rounded), tooltip: 'Texto', onPressed: _fontSheet),
                    IconButton.filledTonal(
                      icon: const Icon(Icons.edit_rounded),
                      tooltip: 'Renombrar',
                      onPressed: _busy ? null : _rename,
                    ),
                    PopupMenuButton<String>(
                      onSelected: (a) {
                        switch (a) {
                          case 'auto':
                            _autoRename();
                          case 'speed':
                            _speedSheet();
                          case 'move':
                            _move();
                          case 'delete':
                            _delete();
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                            value: 'auto',
                            child: ListTile(
                                leading: Icon(Icons.auto_fix_high_rounded), title: Text('Renombrar automático'))),
                        if (isPdf)
                          const PopupMenuItem(
                              value: 'speed',
                              child: ListTile(leading: Icon(Icons.speed_rounded), title: Text('Velocidad del scroll'))),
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
            Expanded(child: ClipRect(child: _book())),
            Material(
              color: cs.surfaceContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: !_busy && _i > 0 ? () => _go(-1) : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                      label: const Text('Anterior'),
                    ),
                    Expanded(
                      child: Center(
                        child: TextButton.icon(
                          onPressed: _busy ? null : _rename,
                          icon: const Icon(Icons.edit_rounded, size: 18),
                          label: Text('${_i + 1} / ${_paths.length}'),
                        ),
                      ),
                    ),
                    FilledButton.tonal(
                      onPressed: !_busy && _i < _paths.length - 1 ? () => _go(1) : null,
                      child: const Row(mainAxisSize: MainAxisSize.min, children: [
                        Text('Siguiente'),
                        SizedBox(width: 4),
                        Icon(Icons.chevron_right_rounded),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
