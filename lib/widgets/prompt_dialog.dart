import 'package:flutter/material.dart';

import '../services/file_ops.dart';

/// Diálogo de texto simple. Devuelve el texto (recortado) o null.
class PromptDialog extends StatefulWidget {
  final String title, label, action, initial;
  final bool fileName;
  final bool fat;
  const PromptDialog({
    super.key,
    required this.title,
    required this.label,
    required this.action,
    this.initial = '',
    this.fileName = false,
    this.fat = false,
  });

  @override
  State<PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<PromptDialog> {
  late final TextEditingController _c = TextEditingController(text: widget.initial)
    ..selection = TextSelection.collapsed(offset: widget.initial.length);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  String? get _err =>
      (_c.text.isEmpty || !widget.fileName) ? null : FileOps.validateName(_c.text, fat: widget.fat);
  bool get _ok => _c.text.trim().isNotEmpty && _err == null;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _c,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (_ok) Navigator.pop(context, _c.text.trim());
        },
        decoration: InputDecoration(labelText: widget.label, errorText: _err, border: const OutlineInputBorder()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: _ok ? () => Navigator.pop(context, _c.text.trim()) : null,
          child: Text(widget.action),
        ),
      ],
    );
  }
}
