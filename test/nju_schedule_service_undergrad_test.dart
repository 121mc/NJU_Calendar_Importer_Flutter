import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nju_calendar_importer_flutter/models/login_models.dart';
import 'package:nju_calendar_importer_flutter/models/nju_semester.dart';
import 'package:nju_calendar_importer_flutter/models/school_type.dart';
import 'package:nju_calendar_importer_flutter/services/auth_service.dart';
import 'package:nju_calendar_importer_flutter/services/calendar_import_metadata.dart';
import 'package:nju_calendar_importer_flutter/services/holiday_service.dart';
import 'package:nju_calendar_importer_flutter/services/nju_schedule_service.dart';
import 'package:nju_calendar_importer_flutter/services/storage_service.dart';

class FakeAuthService extends AuthService {
  FakeAuthService(this._dio) : super(StorageService());

  final Dio _dio;

  @override
  Future<Dio> buildAuthenticatedDio(SessionInfo session) async => _dio;
}

void main() {
  SessionInfo undergradSession() => const SessionInfo(
        username: '251250001',
        schoolType: SchoolType.undergrad,
        cookiesByBaseUrl: {},
      );

  SessionInfo graduateSession() => const SessionInfo(
        username: '123456789012',
        schoolType: SchoolType.graduate,
        cookiesByBaseUrl: {},
      );

  test('HTML from semester API reports a concise login error', () async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: '<!DOCTYPE html><html><body>login</body></html>',
          )),
        ),
      );
    final auth = FakeAuthService(dio);
    final service = NjuScheduleService(auth);

    expect(await auth.isSessionReady(undergradSession()), isFalse);

    await expectLater(
      service.fetchUndergradSemesterOptions(undergradSession()),
      throwsA(predicate((error) =>
          error.toString().contains('返回了网页而非课表数据') &&
          !error.toString().contains('<!DOCTYPE html>'))),
    );
  });

  test('fetches undergrad semesters and marks current semester', () async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.endsWith('/dqxnxq.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'dqxnxq': {
                        'rows': [
                          {'DM': '2025-2026-2', 'MC': '2025-2026学年 第2学期'},
                        ],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxjcs.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxjcs': {
                        'rows': [
                          {
                            'XN': '2026-2027',
                            'XQ': '1',
                            'XQKSRQ': '2026-08-24 00:00:00',
                            'ZZC': 20,
                          },
                          {
                            'XN': '2025-2026',
                            'XQ': '2',
                            'XQKSRQ': '2026-03-02 00:00:00',
                            'ZZC': 18,
                          },
                        ],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

    final service = NjuScheduleService(FakeAuthService(dio),
        holidayService: EmptyHolidayService());
    final result =
        await service.fetchUndergradSemesterOptions(undergradSession());

    expect(result.currentSemesterId, '2025-2026-2');
    expect(result.semesters.length, 2);
    expect(result.semesters.first.id, '2026-2027-1');
    expect(result.semesters[1].id, '2025-2026-2');
    expect(result.semesters[1].isCurrent, isTrue);
  });

  test('current undergrad fetch ignores malformed non-current semester rows',
      () async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.endsWith('/dqxnxq.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'dqxnxq': {
                        'rows': [
                          {'DM': '2025-2026-2', 'MC': '2025-2026学年 第2学期'},
                        ],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxjcs.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxjcs': {
                        'rows': [
                          {
                            'XN': '2024-2025',
                            'XQ': '1',
                            'XQKSRQ': '',
                            'ZZC': 18,
                          },
                          {
                            'XN': '2025-2026',
                            'XQ': '2',
                            'XQKSRQ': '2026-03-02 00:00:00',
                            'ZZC': 18,
                          },
                        ],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxszhxqkb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxszhxqkb': {
                        'rows': <Map<String, dynamic>>[],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxskclb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxskclb': {'rows': <Map<String, dynamic>>[]},
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxsksap.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxsksap': {
                        'rows': <Map<String, dynamic>>[],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

    final service = NjuScheduleService(FakeAuthService(dio),
        holidayService: EmptyHolidayService());
    final bundle = await service.fetchCurrentSemesterSchedule(
      undergradSession(),
    );

    expect(bundle.semesterId, '2025-2026-2');
  });

  test('undergrad semester options falls back to first semester', () {
    final firstSemester = NjuSemester(
      id: '2026-2027-1',
      name: '2026-2027学年 第1学期',
      year: '2026-2027',
      term: '1',
      start: DateTime(2026, 8, 24),
      end: DateTime(2027, 1, 11).subtract(const Duration(milliseconds: 1)),
      isCurrent: false,
    );
    final secondSemester = NjuSemester(
      id: '2025-2026-2',
      name: '2025-2026学年 第2学期',
      year: '2025-2026',
      term: '2',
      start: DateTime(2026, 3, 2),
      end: DateTime(2026, 7, 6).subtract(const Duration(milliseconds: 1)),
      isCurrent: false,
    );
    final options = UndergradSemesterOptions(
      currentSemesterId: '2025-2026-3',
      currentSemesterName: '2025-2026学年 暑期',
      semesters: [firstSemester, secondSemester],
    );

    expect(options.currentSemester, same(firstSemester));
  });

  test('selected undergrad semester id is submitted to course and exam APIs',
      () async {
    final requests = <RequestOptions>[];
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);

            if (options.path.endsWith('/cxxszhxqkb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxszhxqkb': {
                        'rows': <Map<String, dynamic>>[],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxskclb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxskclb': {'rows': <Map<String, dynamic>>[]},
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxsksap.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxsksap': {
                        'rows': <Map<String, dynamic>>[],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

    final service = NjuScheduleService(FakeAuthService(dio),
        holidayService: EmptyHolidayService());
    final semester = (await service.fetchUndergradScheduleForSemester(
      undergradSession(),
      semesterId: '2025-2026-1',
      semesterName: '2025-2026学年 第1学期',
      semesterStart: DateTime(2025, 8, 25),
      semesterEnd:
          DateTime(2026, 1, 12).subtract(const Duration(milliseconds: 1)),
      includeFinalExams: true,
    ));

    expect(semester.semesterId, '2025-2026-1');
    expect(semester.events, isEmpty);

    final courseRequest = requests.firstWhere(
      (request) => request.path.endsWith('/cxxszhxqkb.do'),
    );
    expect(courseRequest.data['XNXQDM'], '2025-2026-1');

    final courseListRequest = requests.firstWhere(
      (request) => request.path.endsWith('/cxxskclb.do'),
    );
    expect(courseListRequest.data['XNXQDM'], '2025-2026-1');

    final examRequest = requests.firstWhere(
      (request) => request.path.endsWith('/cxxsksap.do'),
    );
    final examPayload =
        jsonDecode(examRequest.data['requestParamStr'] as String)
            as Map<String, dynamic>;
    expect(examPayload['XNXQDM'], '2025-2026-1');
  });

  test('holiday and undergrad schedule requests start concurrently', () async {
    final requestedPaths = <String>[];
    final scheduleRequestsStarted = Completer<void>();
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requestedPaths.add(options.path);
            if (requestedPaths.length == 2) {
              scheduleRequestsStarted.complete();
            }
            final model = options.path.endsWith('/cxxszhxqkb.do')
                ? 'cxxszhxqkb'
                : 'cxxskclb';
            handler.resolve(
              Response(
                requestOptions: options,
                data: {
                  'datas': {
                    model: {'rows': <Map<String, dynamic>>[]},
                  },
                  'code': '0',
                },
              ),
            );
          },
        ),
      );
    final holidayService = BlockingHolidayService();
    final fetch = NjuScheduleService(
      FakeAuthService(dio),
      holidayService: holidayService,
    ).fetchUndergradScheduleForSemester(
      undergradSession(),
      semesterId: '2026-2027-1',
      semesterName: '2026-2027学年 第1学期',
      semesterStart: DateTime(2026, 9, 7),
      semesterEnd: DateTime(2027, 1, 24),
      includeFinalExams: false,
    );

    await Future.wait([
      holidayService.started.future,
      scheduleRequestsStarted.future,
    ]).timeout(const Duration(seconds: 2));

    expect(
      requestedPaths,
      containsAll([
        'https://ehallapp.nju.edu.cn/jwapp/sys/wdkb/modules/xskcb/cxxszhxqkb.do',
        'https://ehallapp.nju.edu.cn/jwapp/sys/wdkb/modules/xskcb/cxxskclb.do',
      ]),
    );

    holidayService.complete();
    await fetch;
  });

  test('undergrad generated descriptions use importer metadata', () async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.endsWith('/cxxszhxqkb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxszhxqkb': {
                        'rows': [
                          {
                            'KSJC': 1,
                            'JSJC': 2,
                            'SKXQ': 1,
                            'SKZC': '1',
                            'KCM': '数据结构',
                            'KCH': 'CS101',
                            'XF': '3',
                            'JASMC': '仙林教学楼101',
                            'JSHS': '张三,李四 13812345678',
                            'JXBMC': '数据结构-001',
                            'SKBJ': '计科一班',
                            'XXXQDM_DISPLAY': '仙林校区',
                          },
                        ],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxskclb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxskclb': {
                        'rows': [
                          {
                            'KCH': 'CS101',
                            'JXBMC': '数据结构-001',
                            'QTXX': '【期中考试】：</br>'
                                '时间：2025-10-25 10:30-12:30</br>'
                                '地点：仙林教学楼102',
                          },
                        ],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxsksap.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxsksap': {
                        'rows': [
                          {
                            'KSRQ': '2025-12-29',
                            'KSKSSJ': '09:00',
                            'KSJSSJ': '11:00',
                            'KCM': '数据结构',
                            'KCH': 'CS101',
                            'XF': '3',
                            'JASMC': '逸夫楼201',
                            'ZJJSXM': '李四',
                            'XQDM_DISPLAY': '鼓楼校区',
                          },
                        ],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

    final service = NjuScheduleService(FakeAuthService(dio),
        holidayService: EmptyHolidayService());
    final bundle = await service.fetchUndergradScheduleForSemester(
      undergradSession(),
      semesterId: '2025-2026-1',
      semesterName: '2025-2026学年 第1学期',
      semesterStart: DateTime(2025, 8, 25),
      semesterEnd:
          DateTime(2026, 1, 12).subtract(const Duration(milliseconds: 1)),
    );

    final course = bundle.events.firstWhere((event) => event.title == '数据结构');
    expect(course.description, contains(CalendarImportMetadata.currentMarker));
    expect(course.description, contains('semester_id=2025-2026-1'));
    expect(course.description, contains('import_key='));
    const commonDetails = '[251250001的课程]\n'
        '课程：CS101，3学分\n'
        '教师：张三,\n'
        '李四 13812345678\n'
        '班级：数据结构-001\n'
        '上课班级：计科一班';
    expect(
      course.description,
      startsWith('$commonDetails\n\n'),
    );
    expect(course.location, '仙林教学楼101');

    final exam = bundle.events.firstWhere(
      (event) => event.title == '数据结构期末考试',
    );
    expect(exam.description, contains(CalendarImportMetadata.currentMarker));
    expect(exam.description, contains('semester_id=2025-2026-1'));
    expect(exam.description, contains('import_key='));
    expect(exam.description, startsWith(commonDetails));
    expect(exam.location, '逸夫楼201');
    final midterm = bundle.events.firstWhere(
      (event) => event.title == '数据结构期中考试',
    );
    expect(midterm.description, startsWith(commonDetails));
    expect(bundle.courses, hasLength(1));
    expect(bundle.courses.single.sessions, hasLength(1));
    expect(bundle.courses.single.midtermExams, hasLength(1));
    expect(bundle.courses.single.finalExams, hasLength(1));
    expect(bundle.courses.single.details.className, '数据结构-001');
    expect(bundle.courses.single.addedClasses, isEmpty);
    expect(bundle.courses.single.rescheduledClasses, isEmpty);
    expect(bundle.courses.single.cancelledClasses, isEmpty);
  });

  test('parses tagged midterm exams from other information', () async {
    Map<String, dynamic> courseRow(
      String name,
      String otherInfo, {
      int weekday = 1,
    }) =>
        {
          'KSJC': 1,
          'JSJC': 2,
          'SKXQ': weekday,
          'SKZC': '',
          'KCM': name,
          'KCH': name,
          'XF': '2.5',
          'JASMC': '原上课教室',
          'JSHS': '张老师',
          'JXBMC': '$name-001',
          'SKBJ': '测试班',
          // Deliberately use an opaque key: only the explicit tag identifies
          // this as the page's “其他信息” value.
          'SOME_OTHER_FIELD': otherInfo,
        };

    final repeated = courseRow(
      '数据结构',
      r'【期中考试】：\</br>时间：2026-04-25 10:30-12:30\</br>地点：馆1-304',
    );
    final rows = <Map<String, dynamic>>[
      repeated,
      {...repeated, 'SKXQ': 2},
      courseRow(
        '高等数学',
        '【期中考试】:<br>时间: 2026-04-26 08:00-09:30<br>地点: 教101'
            '【期中考试】：<br/>时间：2026-05-20 14:00～15:30',
      ),
      courseRow(
        '大学物理',
        '【期中考试】：\n时间：2026-05-02 18:30-20:00\n地点：自由文本地点',
      ),
      {
        ...courseRow('微积分II', '占位文本'),
        'KCM': null,
        'SOME_OTHER_FIELD': {
          'display': '&#12304;期中考试&#12305;：&lt;/br&gt;'
              '时间：2026-04-25 10：30-12：30&lt;/br&gt;地点：馆1-304',
        },
      },
      courseRow(
        '无效信息',
        '其他安排：2026-05-03 10:00-11:00\n'
            '【期中考试】：\n时间：2026-02-30 10:00-11:00',
      ),
    ];
    final scheduleRows = rows.map((row) {
      final copy = Map<String, dynamic>.from(row);
      copy.remove('SOME_OTHER_FIELD');
      if (copy['JXBMC'] == '微积分II-001') {
        copy['KCM'] = '微积分II';
      }
      return copy;
    }).toList();

    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.endsWith('/cxxszhxqkb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxszhxqkb': {'rows': scheduleRows},
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxskclb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxskclb': {'rows': rows},
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxsksap.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxsksap': {'rows': <Map<String, dynamic>>[]},
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

    final bundle = await NjuScheduleService(FakeAuthService(dio),
            holidayService: EmptyHolidayService())
        .fetchUndergradScheduleForSemester(
      undergradSession(),
      semesterId: '2025-2026-2',
      semesterName: '2025-2026学年 第2学期',
      semesterStart: DateTime(2026, 3, 2),
      semesterEnd: DateTime(2026, 7, 5),
    );

    expect(bundle.events, hasLength(5));
    expect(bundle.examCount, 5);
    expect(bundle.courses, hasLength(5));
    expect(
      bundle.courses
          .firstWhere((course) => course.details.courseName == '微积分II')
          .midtermExams,
      hasLength(1),
    );
    expect(
      bundle.events.map((event) => event.title),
      containsAll([
        '数据结构期中考试',
        '高等数学期中考试',
        '大学物理期中考试',
        '微积分II期中考试',
      ]),
    );
    expect(
      bundle.events
          .firstWhere((event) => event.start == DateTime(2026, 4, 25, 10, 30))
          .location,
      '馆1-304',
    );
    expect(
      bundle.events
          .firstWhere((event) => event.start == DateTime(2026, 5, 20, 14))
          .location,
      isNull,
    );
    expect(
      bundle.events.every(
        (event) =>
            !event.description.contains('类型：') &&
            !event.description.contains('其他信息：'),
      ),
      isTrue,
    );
  });

  test('applies undergrad cancellations, makeup classes and reschedules',
      () async {
    const adjustmentInfo = '【调课】(第1周 周一 1-2节 原教室) 临时调整教室为(新教室),'
        '【调课】(第1周 周一 1-2节 PX2207815,LS2409001) 临时调整教师为(新教师),'
        '【停课】(第4周 周一 1-2节) 发生临时停课,'
        '【停课】(第2周 周一 1-2节) 发生临时停课,'
        '【调课】(第3周 周一 1-2节 备用教室) 临时调整教室为(补课教室待确认),'
        '【停课】(第9周 周一 1-2节) 发生临时停课,'
        '【补课】(第16周 周四 7-8节) 有补课，上课教师为（李重）,上课教室为（费A-318）,'
        '【调课】(第5周 周一 1-2节) 临时调整时间为(第5周 周二 3-4节)';
    final scheduleRows = <Map<String, dynamic>>[
      {
        'KSJC': 1,
        'JSJC': 2,
        'SKXQ': 1,
        'SKZC': '11111',
        'KCM': '数据结构',
        'KCH': 'CS101',
        'JASMC': '原教室',
        'JSHS': '张老师',
        'JXBMC': '数据结构-001',
      },
      {
        'KSJC': 1,
        'JSJC': 2,
        'SKXQ': 1,
        'SKZC': '0010',
        'KCM': '数据结构',
        'KCH': 'CS101',
        'JASMC': '备用教室',
        'JSHS': '张老师',
        'JXBMC': '数据结构-001',
      },
    ];
    final listRow = <String, dynamic>{
      'KCM': '数据结构',
      'KCH': 'CS101',
      'JXBMC': '数据结构-001',
      'OPAQUE_ADJUSTMENT_FIELD': adjustmentInfo,
    };
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.endsWith('/cxxszhxqkb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxszhxqkb': {'rows': scheduleRows},
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxskclb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxskclb': {
                        // Repeated rows must not apply the same change twice.
                        'rows': [listRow, Map<String, dynamic>.from(listRow)],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

    final bundle = await NjuScheduleService(FakeAuthService(dio),
            holidayService: EmptyHolidayService())
        .fetchUndergradScheduleForSemester(
      undergradSession(),
      semesterId: '2026-2027-1',
      semesterName: '2026-2027学年 第1学期',
      semesterStart: DateTime(2026, 9, 7),
      semesterEnd: DateTime(2027, 1, 24),
      includeFinalExams: false,
    );

    final course = bundle.courses.single;
    expect(course.addedClasses, hasLength(1));
    expect(course.cancelledClasses, hasLength(3));
    expect(course.rescheduledClasses, hasLength(4));
    expect(course.unparsedScheduleChanges, isEmpty);
    expect(course.details.teacher, '张老师');

    expect(course.sessions, hasLength(5));
    expect(
      course.sessions.any((event) => event.start == DateTime(2026, 9, 14, 8)),
      isFalse,
    );
    expect(
      course.sessions.any((event) => event.start == DateTime(2026, 9, 28, 8)),
      isFalse,
    );

    final firstWeek = course.sessions.singleWhere(
      (event) => event.start == DateTime(2026, 9, 7, 8),
    );
    expect(firstWeek.location, '新教室');
    expect(firstWeek.description, contains('教师：新教师'));
    expect('新教师'.allMatches(firstWeek.description), hasLength(1));
    expect(firstWeek.description, isNot(contains('张老师')));
    expect(
        firstWeek.description, contains('import_key=${firstWeek.importKey}'));

    final thirdWeekEvents = course.sessions
        .where((event) => event.start == DateTime(2026, 9, 21, 8))
        .toList();
    expect(thirdWeekEvents.map((event) => event.location),
        unorderedEquals(['原教室', '补课教室待确认']));
    expect(
      thirdWeekEvents
          .firstWhere((event) => event.location == '补课教室待确认')
          .description,
      contains('import_key='),
    );
    final moved = course.sessions.singleWhere(
      (event) => event.start == DateTime(2026, 10, 6, 10, 10),
    );
    expect(moved.end, DateTime(2026, 10, 6, 12));
    expect(
        course.sessions.any((event) => event.start == DateTime(2026, 10, 5, 8)),
        isFalse);
    final makeup = course.sessions.singleWhere(
      (event) => event.start == DateTime(2026, 12, 24, 16, 10),
    );
    expect(makeup.end, DateTime(2026, 12, 24, 18));
    expect(makeup.location, '费A-318');
    expect(makeup.description, contains('本次授课教师：李重'));
    expect(bundle.events, hasLength(5));
  });

  test('keeps schedule changes isolated between classes of one course',
      () async {
    final scheduleRows = <Map<String, dynamic>>[
      {
        'KSJC': 1,
        'JSJC': 2,
        'SKXQ': 1,
        'SKZC': '1',
        'KCM': '形势与政策',
        'KCH': '00000080G',
        'JASMC': '教105',
        'JXBMC': '形势与政策37班',
      },
      {
        'KSJC': 1,
        'JSJC': 2,
        'SKXQ': 1,
        'SKZC': '1',
        'KCM': '形势与政策',
        'KCH': '00000080G',
        'JASMC': '教105',
        'JXBMC': '形势与政策40班',
      },
    ];
    final listRows = <Map<String, dynamic>>[
      {
        'KCM': '形势与政策',
        'KCH': '00000080G',
        'JXBMC': '形势与政策40班',
        'ADJUSTMENT': '【停课】(第1周 周一 1-2节) 发生临时停课',
      },
      {
        'KCM': '形势与政策',
        'KCH': '00000080G',
        'JXBMC': '形势与政策37班',
      },
    ];
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.endsWith('/cxxszhxqkb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxszhxqkb': {'rows': scheduleRows},
                    },
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/cxxskclb.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'cxxskclb': {'rows': listRows},
                    },
                  },
                ),
              );
              return;
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

    final bundle = await NjuScheduleService(FakeAuthService(dio))
        .fetchUndergradScheduleForSemester(
      undergradSession(),
      semesterId: '2026-2027-1',
      semesterName: '2026-2027学年 第1学期',
      semesterStart: DateTime(2026, 9, 7),
      semesterEnd: DateTime(2027, 1, 24),
      includeFinalExams: false,
    );

    final class37 = bundle.courses.singleWhere(
      (course) => course.details.className == '形势与政策37班',
    );
    final class40 = bundle.courses.singleWhere(
      (course) => course.details.className == '形势与政策40班',
    );
    expect(class37.sessions, hasLength(1));
    expect(class37.cancelledClasses, isEmpty);
    expect(class40.sessions, isEmpty);
    expect(class40.cancelledClasses, hasLength(1));
  });

  test('graduate generated descriptions use importer metadata', () async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.endsWith('/kfdxnxqcx.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'kfdxnxqcx': {
                        'rows': [
                          {
                            'XNXQDM': '2020-2021-1',
                            'XNXQDM_DISPLAY': '2020-2021学年 第1学期',
                            'KBKFRQ': '2020-09-07 00:00:00',
                          },
                        ],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.endsWith('/xspkjgcx.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'xspkjgcx': {
                        'rows': [
                          {
                            'BJMC': '高级算法班',
                            'XQ': 1,
                            'KSJCDM': 1,
                            'JSJCDM': 2,
                            'JASMC': '仙林教学楼201',
                            'KCDM': 'GRAD101',
                            'XF': '2.5',
                            'KSSJ': 800,
                            'JSSJ': 950,
                            'ZCBH': '1',
                            'KCMC': '高级算法',
                            'JSXM': '王五',
                            'XKBZ': '请带教材',
                          },
                        ],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            if (options.path.contains('/xsjxrwcx.do')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'datas': {
                      'xsjxrwcx': {
                        'rows': [
                          {
                            'KCDM': 'GRAD101',
                            'XQDM_DISPLAY': '鼓楼校区',
                          },
                        ],
                      },
                    },
                    'code': '0',
                  },
                ),
              );
              return;
            }
            handler.reject(DioException(requestOptions: options));
          },
        ),
      );

    final service = NjuScheduleService(FakeAuthService(dio),
        holidayService: EmptyHolidayService());
    final bundle = await service.fetchCurrentSemesterSchedule(
      graduateSession(),
    );

    expect(bundle.semesterId, '2020-2021-1');
    expect(bundle.events, hasLength(1));
    expect(bundle.courses, hasLength(1));
    expect(bundle.courses.single.sessions, hasLength(1));
    final description = bundle.events.single.description;
    expect(description, contains(CalendarImportMetadata.currentMarker));
    expect(description, contains('semester_id=2020-2021-1'));
    expect(description, contains('import_key='));
    expect(description, startsWith('[123456789012的课程]\n课程：GRAD101，2.5学分\n'));
    expect(description, contains('教师：王五'));
    expect(description, contains('班级：高级算法班'));
    expect(description, isNot(contains('上课班级：')));
    expect(description, contains('选课备注：请带教材'));
    expect(bundle.events.single.location, '仙林教学楼201');
  });
}

class EmptyHolidayService extends HolidayService {
  @override
  Future<List<HolidayRule>> fetch(String semesterId) async => [];
}

class BlockingHolidayService extends HolidayService {
  final started = Completer<void>();
  final _result = Completer<List<HolidayRule>>();

  @override
  Future<List<HolidayRule>> fetch(String semesterId) {
    started.complete();
    return _result.future;
  }

  void complete() {
    _result.complete(const []);
  }
}
