import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../globals.dart';
import '../../pages/calendar_page/calendar_utils.dart';
import 'weekly_schedule_report.dart';

/// Вибір тижня та посадовців для розкладу занять.
class WeeklyScheduleDialog extends StatefulWidget {
  final String groupId;
  final bool canEditSignatories;
  final WeeklyScheduleSignatories? signatories;
  final void Function(DateTime weekStart, WeeklyScheduleSignatories signatories)
  onGenerate;

  const WeeklyScheduleDialog({
    super.key,
    required this.groupId,
    required this.canEditSignatories,
    required this.signatories,
    required this.onGenerate,
  });

  @override
  State<WeeklyScheduleDialog> createState() => _WeeklyScheduleDialogState();
}

class _WeeklyScheduleDialogState extends State<WeeklyScheduleDialog> {
  static const _labels = {
    'scheduleOwner': 'Розклад занять (кого? чого?)',
    'approverPosition': 'Затверджує: посада',
    'approverRank': 'Затверджує: звання',
    'approverName': 'Затверджує: ім’я та ПРІЗВИЩЕ',
    'headPosition': 'Підписує: посада (верхній рядок)',
    'headRank': 'Підписує: звання (ліворуч)',
    'headName': 'Підписує: ім’я та ПРІЗВИЩЕ (праворуч)',
  };

  final _formKey = GlobalKey<FormState>();
  late final Map<String, String> _saved =
      widget.signatories?.toMap() ??
      const {'scheduleOwner': WeeklyScheduleSignatories.defaultScheduleOwner};
  late final Map<String, TextEditingController> _controllers = {
    for (final key in _labels.keys)
      key: TextEditingController(text: _saved[key] ?? ''),
  };
  DateTime _weekStart = CalendarUtils.getStartOfWeek(DateTime.now());
  bool _isSaving = false;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickWeek() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _weekStart,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
      helpText: 'Оберіть будь-який день тижня',
      locale: const Locale('uk'),
    );
    if (date != null && mounted) {
      setState(() => _weekStart = CalendarUtils.getStartOfWeek(date));
    }
  }

  void _shiftWeek(int weeks) => setState(
    () => _weekStart = DateTime(
      _weekStart.year,
      _weekStart.month,
      _weekStart.day + 7 * weeks,
    ),
  );

  Future<void> _generate() async {
    if (!_formKey.currentState!.validate()) return;

    final values = {
      for (final entry in _controllers.entries)
        entry.key: entry.value.text.trim(),
    };
    final signatories = WeeklyScheduleSignatories.fromMap(values);
    if (values.entries.any((entry) => _saved[entry.key] != entry.value)) {
      setState(() => _isSaving = true);
      try {
        await signatories.save(widget.groupId);
      } catch (e) {
        if (!mounted) return;
        setState(() => _isSaving = false);
        Globals.errorNotificationManager.showError(
          'Не вдалося зберегти дані посадовців: $e',
        );
        return;
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onGenerate(_weekStart, signatories);
  }

  @override
  Widget build(BuildContext context) {
    final formatter = DateFormat('dd.MM.yyyy');
    final weekEnd = CalendarUtils.getEndOfWeek(_weekStart);
    final canGenerate =
        !_isSaving && (widget.canEditSignatories || widget.signatories != null);

    return AlertDialog(
      title: const Text('Розклад занять на тиждень'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Попередній тиждень',
                      onPressed: () => _shiftWeek(-1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _pickWeek,
                        child: Text(
                          '${formatter.format(_weekStart)} - '
                          '${formatter.format(weekEnd)}',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Наступний тиждень',
                      onPressed: () => _shiftWeek(1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (widget.canEditSignatories)
                  ExpansionTile(
                    title: const Text('Назва та посадовці'),
                    subtitle: const Text('Зберігаються для всієї групи'),
                    initiallyExpanded: widget.signatories == null,
                    maintainState: true,
                    tilePadding: EdgeInsets.zero,
                    children: [
                      for (final entry in _labels.entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: TextFormField(
                            controller: _controllers[entry.key],
                            maxLines:
                                entry.key.endsWith('Position') ||
                                    entry.key == 'scheduleOwner'
                                ? null
                                : 1,
                            decoration: InputDecoration(
                              labelText: entry.value,
                              border: const OutlineInputBorder(),
                            ),
                            validator: (value) => (value ?? '').trim().isEmpty
                                ? 'Заповніть поле'
                                : null,
                          ),
                        ),
                    ],
                  )
                else if (widget.signatories == null)
                  const Text(
                    'Редактор або адміністратор групи має спершу заповнити '
                    'посадовців для підпису.',
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Скасувати'),
        ),
        FilledButton.icon(
          onPressed: canGenerate ? _generate : null,
          icon: const Icon(Icons.file_download, size: 18),
          label: const Text('Генерувати'),
        ),
      ],
    );
  }
}
