import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/models/lesson_model.dart';
import 'package:flutter_application_1/pages/calendar_page/calendar_utils.dart';
import 'package:flutter_application_1/services/reports/weekly_schedule_dialog.dart';
import 'package:flutter_application_1/services/reports/weekly_schedule_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(() => initializeDateFormatting('uk'));

  test('заповнює тиждень за бланком', () {
    final xml = _build([
      _lesson(DateTime(2026, 12, 28, 13), title: 'Т2', description: 'Друга'),
      _lesson(DateTime(2026, 12, 28, 9), title: 'Т1', description: 'A < B & C'),
      _lesson(DateTime(2026, 12, 28, 15), title: 'Т3'),
      _lesson(DateTime(2026, 12, 28, 17), title: 'Збір\n{{place}}'),
      _lesson(DateTime(2026, 12, 29, 9), title: 'Зняте', status: 'cancelled'),
    ]);
    final text = xml.replaceAll(RegExp('<[^>]+>'), '|');

    // 2 рядки шапки + 4 заняття понеділка + 5 порожніх днів по рядку.
    expect('<w:tr>'.allMatches(xml), hasLength(11));
    expect('<w:trHeight w:val="1200"/>'.allMatches(xml), hasLength(5));
    expect(
      text,
      contains('на період з «28» грудня 2026 року по «02» січня 2027 року'),
    );
    expect(text, contains('|назва з поля|'));
    expect(text, contains('09:00-10:30'));
    expect(text, contains('|A &lt; B &amp; C|'));
    expect(text.indexOf('A &lt; B'), lessThan(text.indexOf('Друга')));
    expect(text, contains('{{place}}')); // текст заняття не є токеном
    expect(text, isNot(contains('Зняте')));
    expect(text, isNot(contains('Неділя')));
    expect(RegExp(r'\{\{\w+\}\}').allMatches(xml), hasLength(1));
  });

  test('у темі немає позначок Т1, Т2', () {
    const cases = {
      ('Т1', 'Саморегуляція'): 'Саморегуляція',
      ('T2', 'Полон'): 'Полон', // латинська T
      ('Т3 НТ4', 'Антидрон'): 'Антидрон',
      ('Т1 VR', 'Перший бій'): 'Перший бій',
      ('Т4 - Артобстріл', ''): 'Артобстріл',
      ('Т5', 'Т5. Смуга'): 'Смуга',
      ('Стройова підготовка', 'Повороти'): 'Стройова підготовка. Повороти',
      ('Танк Т72', ''): 'Танк Т72',
    };
    cases.forEach((lesson, topic) {
      final (title, description) = lesson;
      final xml = _build([
        _lesson(
          DateTime(2027, 1, 4, 9),
          title: title,
          description: description,
        ),
      ]);
      expect(xml.replaceAll(RegExp('<[^>]+>'), '|'), contains('|$topic|'));
    });
  });

  test('додає неділю, якщо в ній є заняття', () {
    final xml = _build([_lesson(DateTime(2027, 1, 10, 9), title: 'Т1')]);

    expect(xml, contains('Неділя'));
    expect(xml, contains('на період з «04» січня по «10» січня 2027 року'));
    // 2 рядки шапки + 6 порожніх днів + неділя з одним заняттям.
    expect('<w:tr>'.allMatches(xml), hasLength(9));
  });

  test('раніше збережені дані отримують типову назву', () {
    final old = _signatories.toMap()..remove('scheduleOwner');
    final restored = WeeklyScheduleSignatories.fromMap(old);

    expect(
      restored.scheduleOwner,
      WeeklyScheduleSignatories.defaultScheduleOwner,
    );
    expect(restored.headName, _signatories.headName);
  });

  test('два заняття на день займають рівно два рядки', () {
    final xml = _build([
      _lesson(DateTime(2027, 1, 4, 9), title: 'Т1'),
      _lesson(DateTime(2027, 1, 4, 11), title: 'Т2'),
    ]);

    expect('<w:tr>'.allMatches(xml), hasLength(9));
    expect('<w:trHeight w:val="600"/>'.allMatches(xml), hasLength(2));
  });

  testWidgets('діалог передає понеділок вибраного тижня', (tester) async {
    DateTime? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: WeeklyScheduleDialog(
          groupId: 'group',
          canEditSignatories: true,
          signatories: _signatories,
          onGenerate: (weekStart, _) => selected = weekStart,
        ),
      ),
    );
    final monday = CalendarUtils.getStartOfWeek(DateTime.now());

    await tester.tap(find.byTooltip('Наступний тиждень'));
    await tester.pump();
    await tester.tap(find.text('Генерувати'));
    await tester.pump();

    expect(selected, DateTime(monday.year, monday.month, monday.day + 7));
  });

  testWidgets('без даних посадовців глядач не може генерувати', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: WeeklyScheduleDialog(
          groupId: 'group',
          canEditSignatories: false,
          signatories: null,
          onGenerate: (_, _) => fail('не має викликатись'),
        ),
      ),
    );

    await tester.tap(find.text('Генерувати'));
    await tester.pump();
    expect(find.textContaining('має спершу заповнити'), findsOneWidget);
  });
}

const _signatories = WeeklyScheduleSignatories(
  scheduleOwner: 'назва з поля',
  approverPosition: 'Посада керівника\nдругий рядок',
  approverRank: 'звання',
  approverName: 'Ім’я ПРІЗВИЩЕ',
  headPosition: 'Посада начальника',
  headRank: 'звання',
  headName: 'Ім’я ПРІЗВИЩЕ',
);

String _build(List<LessonModel> lessons) {
  final bytes = WeeklyScheduleReport.buildDocument(
    template: File(WeeklyScheduleReport.templateAsset).readAsBytesSync(),
    weekDate: lessons.first.startTime,
    lessons: lessons,
    signatories: _signatories,
  );
  final document = ZipDecoder()
      .decodeBytes(bytes)
      .findFile('word/document.xml')!;
  return utf8.decode(document.content as List<int>);
}

LessonModel _lesson(
  DateTime start, {
  required String title,
  String description = '',
  String status = 'scheduled',
}) => LessonModel(
  id: title,
  title: title,
  description: description,
  startTime: start,
  endTime: start.add(const Duration(minutes: 90)),
  groupId: 'group',
  groupName: 'Група',
  unit: '1 нр',
  instructorId: '',
  instructorName: '',
  location: 'Ділянка №2',
  maxParticipants: 0,
  participants: const [],
  status: status,
  tags: const [],
  createdBy: '',
  createdAt: start,
  updatedAt: start,
);
