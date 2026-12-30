import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../globals.dart';
import '../../models/lesson_model.dart';
import '../../pages/calendar_page/calendar_utils.dart';
import '../dashboard_service.dart';
import 'base_report.dart';

/// Дані бланка: чий це розклад, хто його затверджує й підписує.
///
/// Зберігаються в `groups/{groupId}`, а не в коді чи бланку: репозиторій і
/// веб-збірка публічні.
class WeeklyScheduleSignatories {
  static const _field = 'weeklyScheduleSignatories';
  static const defaultScheduleOwner =
      'циклової комісії психологічної підготовки';

  /// Назва в родовому відмінку, друкується під «РОЗКЛАД ЗАНЯТЬ».
  final String scheduleOwner;
  final String approverPosition;
  final String approverRank;
  final String approverName;
  final String headPosition;
  final String headRank;
  final String headName;

  const WeeklyScheduleSignatories({
    this.scheduleOwner = defaultScheduleOwner,
    required this.approverPosition,
    required this.approverRank,
    required this.approverName,
    required this.headPosition,
    required this.headRank,
    required this.headName,
  });

  factory WeeklyScheduleSignatories.fromMap(Map<String, dynamic> map) {
    String read(String key) => (map[key] ?? '').toString();
    final scheduleOwner = read('scheduleOwner');
    return WeeklyScheduleSignatories(
      // Дані, збережені до появи поля, його не містять.
      scheduleOwner: scheduleOwner.isEmpty
          ? defaultScheduleOwner
          : scheduleOwner,
      approverPosition: read('approverPosition'),
      approverRank: read('approverRank'),
      approverName: read('approverName'),
      headPosition: read('headPosition'),
      headRank: read('headRank'),
      headName: read('headName'),
    );
  }

  Map<String, String> toMap() => {
    'scheduleOwner': scheduleOwner,
    'approverPosition': approverPosition,
    'approverRank': approverRank,
    'approverName': approverName,
    'headPosition': headPosition,
    'headRank': headRank,
    'headName': headName,
  };

  static DocumentReference<Map<String, dynamic>> _groupDoc(String groupId) =>
      FirebaseFirestore.instance.collection('groups').doc(groupId);

  static Future<WeeklyScheduleSignatories?> load(String groupId) async {
    final data = (await _groupDoc(groupId).get()).data()?[_field];
    return data is Map
        ? WeeklyScheduleSignatories.fromMap(Map<String, dynamic>.from(data))
        : null;
  }

  Future<void> save(String groupId) =>
      _groupDoc(groupId).set({_field: toMap()}, SetOptions(merge: true));
}

/// Розклад занять на тиждень за затвердженим бланком Word.
class WeeklyScheduleReport extends BaseReport {
  static const reportId = 'weekly_schedule';
  static const templateAsset = 'assets/report_templates/weekly_schedule.docx';
  static const _documentPath = 'word/document.xml';
  static const _minRowHeight = 505;
  // Щоб у рядках дня вмістилися вертикальні назва й дата.
  static const _minDayHeight = 1200;
  static const _weekdays = [
    'Понеділок',
    'Вівторок',
    'Середа',
    'Четвер',
    'П’ятниця',
    'Субота',
    'Неділя',
  ];

  @override
  String get id => reportId;

  @override
  String get name => 'Розклад занять на тиждень';

  @override
  String get description =>
      'Розклад занять групи на тиждень за затвердженим бланком';

  @override
  IconData get icon => Icons.calendar_view_week;

  @override
  String get category => 'calendar';

  @override
  List<ReportFormat> get supportedFormats => [ReportFormat.docx];

  @override
  bool get requiresParameters => true;

  @override
  String? validateParameters(Map<String, dynamic>? parameters) =>
      parameters?['signatories'] is WeeklyScheduleSignatories
      ? null
      : 'Не заповнено дані посадовців для підпису';

  @override
  String getDefaultFileName({
    required ReportFormat format,
    required DateTime startDate,
    required DateTime endDate,
    Map<String, dynamic>? parameters,
  }) {
    final formatter = DateFormat('dd.MM.yyyy');
    return 'Розклад_занять_${formatter.format(startDate)}-'
        '${formatter.format(endDate)}.${format.extension}';
  }

  /// Генерує розклад на календарний тиждень, до якого належить [startDate].
  @override
  Future<Uint8List> generate({
    required ReportFormat format,
    required DateTime startDate,
    required DateTime endDate,
    Map<String, dynamic>? parameters,
  }) async {
    final lessons = await DashboardService().getLessonsForPeriod(
      startDate: CalendarUtils.getStartOfWeek(startDate),
      endDate: CalendarUtils.getEndOfWeek(startDate),
    );
    if (lessons.isEmpty) {
      throw Exception('За вказаний тиждень не знайдено занять');
    }

    final template = await rootBundle.load(templateAsset);
    return buildDocument(
      template: template.buffer.asUint8List(
        template.offsetInBytes,
        template.lengthInBytes,
      ),
      weekDate: startDate,
      lessons: lessons,
      signatories: parameters!['signatories'] as WeeklyScheduleSignatories,
    );
  }

  static Uint8List buildDocument({
    required Uint8List template,
    required DateTime weekDate,
    required List<LessonModel> lessons,
    required WeeklyScheduleSignatories signatories,
  }) {
    final result = Archive();
    for (final file in ZipDecoder().decodeBytes(template).files) {
      var content = file.content as List<int>;
      if (file.name == _documentPath) {
        content = utf8.encode(
          _fillDocument(utf8.decode(content), weekDate, lessons, signatories),
        );
      }
      result.addFile(ArchiveFile(file.name, content.length, content));
    }
    return Uint8List.fromList(ZipEncoder().encode(result)!);
  }

  static String _fillDocument(
    String xml,
    DateTime weekDate,
    List<LessonModel> lessons,
    WeeklyScheduleSignatories signatories,
  ) {
    // У бланку після двох рядків шапки йдуть рядки-зразки:
    // перший рядок дня (з назвою та датою) і наступні рядки дня.
    final rows = RegExp(r'<w:tr>.*?</w:tr>', dotAll: true).allMatches(xml);
    final firstRow = rows.elementAt(2);
    final nextRow = rows.elementAt(3);

    final sorted =
        lessons.where((lesson) => lesson.status != 'cancelled').toList()
          ..sort((a, b) => a.startTime.compareTo(b.startTime));
    List<LessonModel> lessonsOn(DateTime day) => sorted
        .where((lesson) => CalendarUtils.isSameDay(lesson.startTime, day))
        .toList();

    // Бланк містить Пн-Сб; неділю додаємо лише тоді, коли в ній є заняття.
    final week = CalendarUtils.getWeekDays(weekDate);
    final days = lessonsOn(week.last).isEmpty ? week.sublist(0, 6) : week;

    final table = StringBuffer();
    for (final day in days) {
      final dayLessons = lessonsOn(day);
      // Зайвих порожніх рядків немає, щоб розклад частіше вміщався на сторінку.
      final rowCount = max(1, dayLessons.length);
      final height = max(_minRowHeight, (_minDayHeight / rowCount).ceil());
      for (var i = 0; i < rowCount; i++) {
        final row = (i == 0 ? firstRow : nextRow)[0]!.replaceFirst(
          '<w:trHeight w:val="$_minRowHeight"/>',
          '<w:trHeight w:val="$height"/>',
        );
        table.write(_fillRow(row, day, dayLessons.elementAtOrNull(i)));
      }
    }

    // Частини до й після таблиці заповнюємо окремо, щоб не чіпати тексти занять.
    final values = {
      ...signatories.toMap(),
      'period': _period(days.first, days.last),
    };
    return _fillTokens(xml.substring(0, firstRow.start), values) +
        table.toString() +
        _fillTokens(xml.substring(nextRow.end), values);
  }

  static String _fillRow(String row, DateTime day, LessonModel? lesson) =>
      _fillTokens(row, {
        'weekday': _weekdays[day.weekday - 1],
        'date': DateFormat('dd.MM.yyyy').format(day),
        'time': lesson?.timeString ?? '',
        'unit': lesson?.unit ?? '',
        'topic': lesson == null ? '' : _topic(lesson),
        'place': lesson?.location ?? '',
      });

  /// Позначки на початку тексту: «Т1», «Т3 НТ4», «Т1, Т2 -» (Т буває латинська).
  static final _topicCodes = RegExp(
    r'^(?:[НH]?[ТT]\s?\d+(?:\.\d+)*(?![\p{L}\d])[\s.,:;/+–—-]*)+',
    unicode: true,
  );

  /// Якщо назва заняття починається з позначки, тема записана в описі.
  static String _topic(LessonModel lesson) {
    final title = lesson.title.trim();
    final plainTitle = title.replaceFirst(_topicCodes, '');
    final description = lesson.description.trim().replaceFirst(_topicCodes, '');
    if (plainTitle != title && description.isNotEmpty) return description;
    return [
      plainTitle,
      description,
    ].where((part) => part.isNotEmpty).join('. ');
  }

  static String _period(DateTime start, DateTime end) {
    // Окремий 'MMMM' дав би називний відмінок («січень» замість «січня»).
    final format = DateFormat('«dd» MMMM', 'uk').format;
    final startYear = start.year == end.year ? '' : ' ${start.year} року';
    return 'з ${format(start)}$startYear по ${format(end)} ${end.year} року';
  }

  static String _fillTokens(String xml, Map<String, String> values) =>
      xml.replaceAllMapped(
        RegExp(r'\{\{(\w+)\}\}'),
        (match) => _escape(values[match[1]]!),
      );

  static String _escape(String text) => const HtmlEscape(HtmlEscapeMode.element)
      .convert(
        text
            .trim()
            .replaceAll('\r\n', '\n')
            // Керівні символи заборонені в XML: Word не відкрив би файл.
            .replaceAll(RegExp(r'[\x00-\x08\x0B-\x1F]'), ''),
      )
      .replaceAll('\n', '</w:t><w:br/><w:t xml:space="preserve">');
}
