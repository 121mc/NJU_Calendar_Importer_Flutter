import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../models/nju_course.dart';
import 'holiday_service.dart';

const sectionStarts = [
  480,
  540,
  610,
  670,
  840,
  900,
  970,
  1030,
  1110,
  1170,
  1230,
  1290,
  1350
];
const sectionEnds = [
  530,
  590,
  660,
  720,
  890,
  950,
  1020,
  1080,
  1160,
  1220,
  1280,
  1340,
  1400
];

NjuCourseEvent reviseEvent(NjuCourseEvent e,
    {DateTime? start,
    DateTime? end,
    String? location,
    String? teacher,
    String teacherLabel = '教师',
    DateTime? holidayOriginalDate}) {
  start ??= e.start;
  end ??= e.end;
  location ??= e.location;
  final key = sha1
      .convert(utf8
          .encode('${e.courseId}|${e.kind}|${e.title}|$start|$end|$location'))
      .toString();
  var description = e.description.replaceAll(
      RegExp(r'^import_key=.*$', multiLine: true), 'import_key=$key');
  if (holidayOriginalDate != null) {
    description = description.replaceFirst(
      '\n',
      '\n调休：原${holidayOriginalDate.year}年${holidayOriginalDate.month}月${holidayOriginalDate.day}日的课程\n',
    );
  }
  if (teacher != null) {
    final teacherField = RegExp(
      r'^教师：[\s\S]*?(?=\n班级：)|^教师：[^\n]*$',
      multiLine: true,
    );
    final replacement = '$teacherLabel：$teacher';
    description = teacherField.hasMatch(description)
        ? description.replaceFirst(teacherField, replacement)
        : '$description\n$replacement';
  }
  return NjuCourseEvent(
      title: e.title,
      start: start,
      end: end,
      location: location,
      description: description,
      importKey: key,
      courseId: e.courseId,
      kind: e.kind);
}

final _scheduleTag = RegExp(r'^【\s*([^】\r\n]+?)\s*】');
final _scheduleTokens = RegExp(r'【[^】\r\n]+】|[()（）]');
final _slot = RegExp(
  r'^第\s*(\d+)\s*周\s*周([一二三四五六日天])\s*(\d+)\s*[-–—~～至]\s*(\d+)\s*节',
);
final _target = RegExp(r'^(?:临时调整|上课)?(时间|教室|教师)\s*为\s*');
final _targetSeparator = RegExp(r'^[\s,，、;；。]+');
final _trailingSeparator = RegExp(r'[,，、;；\s]+$');

Iterable<String> _scheduleEntries(String text) sync* {
  int? start;
  var depth = 0;
  for (final match in _scheduleTokens.allMatches(text)) {
    final token = match[0]!;
    if (token.startsWith('【') && depth == 0) {
      if (start != null) {
        yield text
            .substring(start, match.start)
            .replaceFirst(_trailingSeparator, '');
      }
      start = match.start;
    } else if (start != null && (token == '(' || token == '（')) {
      depth++;
    } else if (depth > 0 && (token == ')' || token == '）')) {
      depth--;
    }
  }
  if (start != null) {
    yield text.substring(start).replaceFirst(_trailingSeparator, '');
  }
}

({String value, String tail}) _readScheduleGroup(String text, String rawText) {
  if (text.startsWith('(') || text.startsWith('（')) {
    var depth = 1;
    for (var i = 1; i < text.length; i++) {
      switch (text[i]) {
        case '(' || '（':
          depth++;
        case ')' || '）':
          depth--;
          if (depth == 0) {
            return (
              value: text.substring(1, i).trim(),
              tail: text.substring(i + 1).trim()
            );
          }
      }
    }
  }
  throw FormatException('无法识别调课信息：$rawText');
}

({int week, int weekday, int first, int last}) _readScheduleSlot(
  RegExpMatch match,
  String rawText,
) {
  final week = int.parse(match[1]!);
  final weekday = '一二三四五六日'.indexOf(match[2]!.replaceAll('天', '日')) + 1;
  final first = int.parse(match[3]!);
  final last = int.parse(match[4]!);
  if (week < 1 || first < 1 || last < first || last > sectionEnds.length) {
    throw FormatException('无效调课节次：$rawText');
  }
  return (week: week, weekday: weekday, first: first, last: last);
}

Map<String, String> _readScheduleTargets(String text, String rawText) {
  final targets = <String, String>{};
  var remaining = text.replaceFirst(_targetSeparator, '');
  while (remaining.isNotEmpty) {
    final match = _target.firstMatch(remaining);
    if (match == null) throw FormatException('无法识别调课信息：$rawText');
    final kind = match[1]!;
    final group = _readScheduleGroup(remaining.substring(match.end), rawText);
    if (group.value.isEmpty || targets.containsKey(kind)) {
      throw FormatException('无效调课目标：$rawText');
    }
    targets[kind] = group.value;
    remaining = group.tail.replaceFirst(_targetSeparator, '');
  }
  return targets;
}

List<NjuScheduleChange> parseScheduleChanges(Iterable<String> texts) {
  final result = <NjuScheduleChange>[];
  final seen = <String>{};
  for (final text in texts.toSet()) {
    for (final rawText in _scheduleEntries(text)) {
      if (!seen.add(rawText)) continue;
      final tag = _scheduleTag.firstMatch(rawText)!;
      final kind = tag[1];
      final payload = rawText.substring(tag.end).trimLeft();
      if (kind != '停课' && kind != '补课' && kind != '调课') {
        if (RegExp(r'^[（(]\s*第\s*\d+\s*周\s*周|临时调整|发生临时停课|有补课')
            .hasMatch(payload)) {
          throw FormatException('未知调课类型：$rawText');
        }
        continue;
      }
      final source = _readScheduleGroup(payload, rawText);
      final slot = _slot.firstMatch(source.value);
      if (slot == null) throw FormatException('无法识别调课时间：$rawText');
      final (:week, :weekday, :first, :last) = _readScheduleSlot(slot, rawText);
      final original = source.value.substring(slot.end).trim();
      if (kind == '停课') {
        if (original.isNotEmpty ||
            !RegExp(r'^(?:发生临时停课[。.]?)?$').hasMatch(source.tail)) {
          throw FormatException('无法识别停课信息：$rawText');
        }
        result.add(NjuCancelledClass(
          rawText: rawText,
          week: week,
          weekday: weekday,
          startSection: first,
          endSection: last,
        ));
        continue;
      }

      final targets = _readScheduleTargets(
        kind == '补课'
            ? source.tail.replaceFirst(RegExp(r'^有补课'), '')
            : source.tail,
        rawText,
      );
      final room = targets['教室'];
      final teacher = targets['教师'];
      final newTime = targets['时间'];
      if (kind == '补课') {
        if (newTime != null) throw FormatException('无效补课时间：$rawText');
        result.add(NjuAddedClass(
          rawText: rawText,
          week: week,
          weekday: weekday,
          startSection: first,
          endSection: last,
          location: room,
          teacher: teacher,
        ));
        continue;
      }

      if (targets.isEmpty) throw FormatException('无法识别调课信息：$rawText');
      NjuTimeChange? time;
      if (newTime != null) {
        final targetSlot = _slot.firstMatch(newTime);
        if (targetSlot == null || targetSlot.end != newTime.length) {
          throw FormatException('无效调课目标：$rawText');
        }
        final target = _readScheduleSlot(targetSlot, rawText);
        time = NjuTimeChange(
          newWeek: target.week,
          newWeekday: target.weekday,
          newStartSection: target.first,
          newEndSection: target.last,
        );
      }
      result.add(NjuRescheduledClass(
        rawText: rawText,
        week: week,
        weekday: weekday,
        startSection: first,
        endSection: last,
        timeChange: time,
        roomChange: room == null
            ? null
            : NjuRoomChange(
                originalRoom: original.isEmpty ? null : original,
                newRoom: room),
        teacherChange: teacher == null
            ? null
            : NjuTeacherChange(
                originalTeacher:
                    original.isEmpty || room != null ? null : original,
                newTeacher: teacher,
              ),
      ));
    }
  }
  return result;
}

List<NjuCourseEvent> applyScheduleRules(
    List<NjuCourseEvent> sessions,
    DateTime anchor,
    List<NjuScheduleChange> changes,
    List<HolidayRule> holidays,
    {NjuCourseEvent? addedClassTemplate}) {
  DateTime day(DateTime t) => DateTime(t.year, t.month, t.day);
  DateTime date(int week, int weekday) =>
      anchor.add(Duration(days: (week - 1) * 7 + weekday - 1));
  DateTime at(DateTime d, int minutes) =>
      DateTime(d.year, d.month, d.day, minutes ~/ 60, minutes % 60);
  bool matches(NjuCourseEvent e, NjuScheduleChange c) =>
      day(e.start) == day(date(c.week!, c.weekday!)) &&
      e.start == at(e.start, sectionStarts[c.startSection! - 1]) &&
      e.end == at(e.end, sectionEnds[c.endSection! - 1]);
  final originalSessions = {
    for (final session in sessions) _sessionIdentity(session): session,
  }.values;
  final changesBySession = <NjuCourseEvent, List<NjuScheduleChange>>{};
  for (final change in changes.where((c) => c is! NjuAddedClass)) {
    final d = date(change.week!, change.weekday!);
    final start = at(d, sectionStarts[change.startSection! - 1]);
    final end = at(d, sectionEnds[change.endSection! - 1]);
    var matching = <NjuCourseEvent>[];
    for (final event in originalSessions) {
      if (!event.start.isBefore(end) || !event.end.isAfter(start)) continue;
      if (!matches(event, change)) {
        throw FormatException('暂不支持部分节次调课，请核对：${change.rawText}');
      }
      matching.add(event);
    }

    if (change is NjuRescheduledClass) {
      if (matching.isEmpty) {
        throw FormatException('未找到调课对应的原课程，请核对：${change.rawText}');
      }
      final room = change.roomChange;
      if (room != null && matching.length > 1) {
        matching = matching
            .where((event) => event.location == room.originalRoom)
            .toList();
        if (room.originalRoom == null || matching.length != 1) {
          throw FormatException('无法确定调课对应的原教室，请核对：${change.rawText}');
        }
      }
    }
    for (final event in matching) {
      changesBySession.putIfAbsent(event, () => []).add(change);
    }
  }

  final protected = <NjuCourseEvent>{};
  final events = <NjuCourseEvent>[];
  for (final original in originalSessions) {
    final applicable = changesBySession[original] ?? const [];
    if (applicable.any((change) => change is NjuCancelledClass)) continue;

    var event = original;
    var timeChanged = false;
    for (final change in applicable.whereType<NjuRescheduledClass>()) {
      final time = change.timeChange;
      final targetDate = time == null
          ? null
          : date(
              time.newWeek ?? change.week!, time.newWeekday ?? change.weekday!);
      event = reviseEvent(
        event,
        start: targetDate == null
            ? null
            : at(
                targetDate,
                sectionStarts[
                    (time!.newStartSection ?? change.startSection!) - 1]),
        end: targetDate == null
            ? null
            : at(targetDate,
                sectionEnds[(time!.newEndSection ?? change.endSection!) - 1]),
        location: change.roomChange?.newRoom,
        teacher: change.teacherChange?.newTeacher,
      );
      timeChanged |= time != null;
    }
    events.add(event);
    if (timeChanged) protected.add(event);
  }
  for (final c in changes.whereType<NjuAddedClass>()) {
    final template =
        addedClassTemplate ?? (sessions.isEmpty ? null : sessions.first);
    if (template == null) throw const FormatException('补课缺少课程模板');
    final d = date(c.week!, c.weekday!);
    final event = reviseEvent(template,
        start: at(d, sectionStarts[c.startSection! - 1]),
        end: at(d, sectionEnds[c.endSection! - 1]),
        location: c.location,
        teacher: c.teacher,
        teacherLabel: '本次授课教师');
    events.add(event);
    protected.add(event);
  }
  final result = <NjuCourseEvent>[];
  for (final e in events) {
    if (protected.contains(e)) {
      result.add(e);
      continue;
    }
    final rules = holidays.where((h) => h.holiday == day(e.start));
    if (rules.isNotEmpty) {
      final target = rules.single.makeup;
      if (target != null) {
        final moved = reviseEvent(e,
            start: at(target, e.start.hour * 60 + e.start.minute),
            end: at(target, e.end.hour * 60 + e.end.minute),
            holidayOriginalDate: day(e.start));
        // A cancellation explicitly scheduled on the makeup date also wins.
        if (!changes
            .whereType<NjuCancelledClass>()
            .any((c) => matches(moved, c))) {
          result.add(moved);
        }
      }
    } else if (!holidays.any((h) => h.makeup == day(e.start))) {
      result.add(e);
    }
  }
  return {for (final e in result) _sessionIdentity(e): e}.values.toList()
    ..sort((a, b) => a.start.compareTo(b.start));
}

(String, DateTime, DateTime, String?) _sessionIdentity(NjuCourseEvent event) =>
    (event.courseId, event.start, event.end, event.location);
