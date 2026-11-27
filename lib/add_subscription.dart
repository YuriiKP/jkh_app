import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'config.dart';
import 'parser.dart';

/// Диалог добавления подписки. Возвращает строку-источник (URL или Xray JSON)
/// через `Navigator.pop(context, source)`.
class AddSubscriptionDialog extends StatefulWidget {
  const AddSubscriptionDialog({super.key});

  @override
  State<AddSubscriptionDialog> createState() => _AddSubscriptionDialogState();
}

class _AddSubscriptionDialogState extends State<AddSubscriptionDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    final payload = importPayload(text) ?? text;
    setState(() {
      _controller.text = payload;
      _error = null;
    });
  }

  Future<void> _pickFile() async {
    try {
      const typeGroup = XTypeGroup(
        label: 'Конфигурация',
        extensions: ['json', 'txt'],
      );
      final file = await openFile(acceptedTypeGroups: [typeGroup]);
      if (file == null) return;
      final content = (await file.readAsString()).trim();
      if (content.isEmpty) return;
      setState(() {
        _controller.text = content;
        _error = null;
      });
    } catch (_) {
      setState(() => _error = 'Не удалось открыть файл.');
    }
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Введите ссылку или конфигурацию.');
      return;
    }
    Navigator.of(context).pop(importPayload(text) ?? text);
  }

  @override
  Widget build(BuildContext context) {
    final card = cardColor(context);
    return AlertDialog(
      backgroundColor: card,
      title: const Text('Добавить подписку'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              minLines: 1,
              maxLines: 4,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Ссылка или Xray JSON',
                hintText: 'https://…',
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _paste,
                  icon: const Icon(Icons.content_paste),
                  label: const Text('Из буфера'),
                ),
                OutlinedButton.icon(
                  onPressed: _pickFile,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Из файла'),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Добавить')),
      ],
    );
  }
}

/// Кнопка «+», открывающая диалог добавления подписки.
Future<String?> showAddSubscription(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (_) => const AddSubscriptionDialog(),
  );
}

/// Ярлык: ссылка на страницу импорта (используется в footer/подсказках).
String get importHint =>
    'Вставьте ссылку подписки или диплинк $kAppScheme://import?url=…';
