import 'package:flutter_test/flutter_test.dart';
import 'package:nju_calendar_importer_flutter/models/nju_course.dart';
import 'package:nju_calendar_importer_flutter/services/schedule_rules.dart';
import 'package:nju_calendar_importer_flutter/services/holiday_service.dart';
import 'package:dio/dio.dart';

void main() {
  final anchor = DateTime(2026, 9, 7);
  NjuCourseEvent event(int day,
          {NjuCourseEventKind kind = NjuCourseEventKind.session,
          String location = 'A'}) =>
      NjuCourseEvent(
          title: '课程',
          start: DateTime(2026, 9, day, 8),
          end: DateTime(2026, 9, day, 9, 50),
          location: location,
          description: 'semester_id=2026-2027-1\nimport_key=old',
          importKey: 'old',
          courseId: 'c',
          kind: kind);
  final holidays = [HolidayRule(DateTime(2026, 9, 7), DateTime(2026, 9, 12))];
  test('holiday moves source and replaces makeup regular schedule', () {
    final result =
        applyScheduleRules([event(7), event(12)], anchor, [], holidays);
    expect(result.single.start, DateTime(2026, 9, 12, 8));
    expect(result.single.description,
        contains('import_key=${result.single.importKey}'));
  });
  test('add-only course uses supplied metadata template', () {
    final changes = parseScheduleChanges(['【补课】(第1周 周一 1-2节)']);
    final result = applyScheduleRules([], anchor, changes, holidays,
        addedClassTemplate: event(7));
    expect(result.single.start.day, 7);
  });
  test('partial section change reports unsupported input', () {
    final changes = parseScheduleChanges(['【停课】(第1周 周一 1-1节)']);
    expect(() => applyScheduleRules([event(7)], anchor, changes, holidays),
        throwsFormatException);
  });
  test('holiday without makeup removes classes', () {
    expect(
        applyScheduleRules([event(7)], anchor, [], [HolidayRule(anchor, null)]),
        isEmpty);
  });
  test('time change wins on holiday and destination holiday', () {
    final changes =
        parseScheduleChanges(['【调课】(第1周 周一 1-2节) 临时调整时间为(第1周 周六 3-4节)']);
    final result = applyScheduleRules([event(7)], anchor, changes, holidays);
    expect(result.single.start, DateTime(2026, 9, 12, 10, 10));
  });
  test('added class survives holiday and makeup day', () {
    for (final day in ['一', '六']) {
      final changes = parseScheduleChanges(['【补课】(第1周 周$day 1-2节)']);
      final result = applyScheduleRules([event(8)], anchor, changes, holidays);
      expect(result.length, 2);
    }
  });
  test('cancel source prevents holiday resurrection', () {
    final changes = parseScheduleChanges(['【停课】(第1周 周一 1-2节) 发生临时停课']);
    expect(applyScheduleRules([event(7)], anchor, changes, holidays), isEmpty);
  });
  test('cancel makeup suppresses moved class', () {
    final changes = parseScheduleChanges(['【停课】(第1周 周六 1-2节) 发生临时停课']);
    expect(applyScheduleRules([event(7)], anchor, changes, holidays), isEmpty);
  });
  test('room change follows holiday and preserves new location', () {
    final changes = parseScheduleChanges(['【调课】(第1周 周一 1-2节 A) 临时调整教室为(B)']);
    final result = applyScheduleRules([event(7)], anchor, changes, holidays);
    expect(result.single.location, 'B');
    expect(result.single.start.day, 12);
  });
  test('teacher commas do not split a change', () {
    const teacher = '【调课】(第1周 周一 1-2节 001,002) 临时调整教师为(新老师)';
    final changes =
        parseScheduleChanges(['$teacher,【停课】(第2周 周一 1-2节) 发生临时停课', teacher]);
    expect(changes.length, 2);
    final change = changes.first as NjuRescheduledClass;
    expect(change.rawText, teacher);
    expect(change.teacherChange!.originalTeacher, '001,002');
    expect(change.teacherChange!.newTeacher, '新老师');
  });
  test('retains nested parentheses and accepts an empty original room', () {
    const info = '【调课】(第1周 周一 1-2节 ) 临时调整教室为(南园综合楼（食堂所在楼）513)';
    final changes = parseScheduleChanges([info]);
    final room = (changes.single as NjuRescheduledClass).roomChange!;
    expect(room.originalRoom, isNull);
    expect(room.newRoom, '南园综合楼（食堂所在楼）513');
    expect(applyScheduleRules([event(7)], anchor, changes, []).single.location,
        room.newRoom);
  });
  test('only explicit time clauses reschedule the time', () {
    const room = '临时调整教室为(第18周 周四 1-2节借用教室【实验室】)';
    const prefix = '【调课】(第1周 周一 1-2节 A) ';
    final roomOnly = parseScheduleChanges(['$prefix$room']);
    final roomChange = roomOnly.single as NjuRescheduledClass;
    expect(roomChange.timeChange, isNull);
    expect(roomChange.roomChange!.newRoom, '第18周 周四 1-2节借用教室【实验室】');
    expect(applyScheduleRules([event(7)], anchor, roomOnly, []).single.start,
        event(7).start);

    final combined =
        parseScheduleChanges(['$prefix$room，临时调整时间为（第1周 周二 3-4节）']);
    final moved = applyScheduleRules([event(7)], anchor, combined, []).single;
    expect(moved.start, DateTime(2026, 9, 8, 10, 10));
    expect(moved.location, roomChange.roomChange!.newRoom);
  });
  test('room change keeps a parallel session and reports unresolved matches',
      () {
    const info = '【调课】(第1周 周一 1-2节 A) 临时调整教室为(B)';
    final changes = parseScheduleChanges([info]);
    final sessions = [event(7), event(7), event(7, location: 'C')];
    expect(
        applyScheduleRules(sessions, anchor, changes, [])
            .map((e) => e.location),
        unorderedEquals(['B', 'C']));
    final includesRawText = throwsA(isA<FormatException>()
        .having((error) => error.message, 'message', contains(info)));
    expect(() => applyScheduleRules([event(8)], anchor, changes, []),
        includesRawText);
    expect(
        () => applyScheduleRules(
            [event(7, location: 'C'), event(7, location: 'D')],
            anchor,
            changes,
            []),
        includesRawText);
  });
  test('unknown changes fail explicitly', () {
    for (final info in [
      '【调课】未知格式',
      '【未知】(第1周 周一 1-2节) 临时调整时间为(第1周 周二 3-4节)',
      '【调课】(第1周 周一 1-2节 A) 临时调整教室为()',
      '【调课】(第1周 周一 1-2节) 临时调整时间为(第1周 周二 3-4节待定)',
    ]) {
      expect(
          () => parseScheduleChanges([info]),
          throwsA(isA<FormatException>()
              .having((error) => error.message, 'message', contains(info))));
    }
  });
  test('date validation rejects normalized invalid dates', () {
    expect(() => HolidayRule.parseDate('2026-02-30'), throwsFormatException);
  });
  test('holiday request scoped to semester and validates response', () async {
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
        expect(o.queryParameters, {'semester': '2026-2027-1'});
        expect(o.headers.containsKey('Cookie'), isFalse);
        h.resolve(Response(requestOptions: o, data: {
          'semester': '2026-2027-1',
          'rules': [
            {'holiday': '2026-10-01', 'makeup': '2026-10-10'}
          ]
        }));
      }));
    expect((await HolidayService(dio: dio).fetch('2026-2027-1')).single.makeup,
        DateTime(2026, 10, 10));
  });
  test('failed holiday request prevents incomplete schedule', () async {
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(
          onRequest: (o, h) => h.reject(DioException(requestOptions: o))));
    await expectLater(
        HolidayService(dio: dio).fetch('2026-2027-1'), throwsException);
  });
}
