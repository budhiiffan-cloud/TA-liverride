import 'dart:async';

import 'package:flutter/material.dart';

/// A fresh countdown is created every time the confirmation is opened.
class DeleteGroupDialog extends StatefulWidget {
  const DeleteGroupDialog({super.key, required this.groupName});
  final String groupName;

  @override
  State<DeleteGroupDialog> createState() => _DeleteGroupDialogState();
}

class _DeleteGroupDialogState extends State<DeleteGroupDialog> {
  int _seconds = 5;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _seconds--);
      if (_seconds == 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Hapus Grup?'),
    content: Text(
      'Hapus grup “${widget.groupName}”? Seluruh keanggotaan, touring, dan data perjalanan terkait akan dihapus permanen dari database. Tindakan ini tidak dapat dibatalkan.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Batal'),
      ),
      FilledButton(
        onPressed: _seconds > 0 ? null : () => Navigator.pop(context, true),
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
        child: Text(_seconds > 0 ? 'Hapus Grup (${_seconds}s)' : 'Hapus Grup'),
      ),
    ],
  );
}
