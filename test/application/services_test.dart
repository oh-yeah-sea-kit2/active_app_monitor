import 'dart:io';

import 'package:active_app_monitor/application/services/activity_recording_service.dart';
import 'package:active_app_monitor/application/services/activity_service.dart';
import 'package:active_app_monitor/domain/entities/daily_activity.dart';
import 'package:active_app_monitor/domain/entities/monthly_activity.dart';
import 'package:active_app_monitor/domain/entities/activity_error.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';

void main() {
  late MemoryActivitySource source;
  late ActivityRecordingService recording;
  setUp(() {
    source = MemoryActivitySource();
    recording = ActivityRecordingService(source);
  });

  test('同じアプリの監視では重複保存せず、切替時に前の区間を保存する', () async {
    await recording.startNewActivity('Code', null, true);
    final initialWrites = source.saved.length;
    await recording.startNewActivity('Code', null, true);
    expect(source.saved.length, initialWrites);
    await recording.startNewActivity('iTerm2', null, true);
    expect(source.saved.length, initialWrites + 1);
    expect(source.saved.last.appName, 'Code');
    expect(source.saved.last.endTime.isBefore(source.saved.last.startTime),
        isFalse);
    await recording.dispose();
    expect(source.saved.last.appName, 'iTerm2');
  });

  test('Chromeのドメイン切替で前のドメインを保存する', () async {
    await recording.startNewActivity('Google Chrome', 'github.com', true);
    final initialWrites = source.saved.length;
    await recording.startNewActivity('Google Chrome', 'qiita.com', true);
    expect(source.saved.length, initialWrites + 1);
    expect(source.saved.last.details['open_url'], 'github.com');
    await recording.dispose();
    expect(source.saved.last.details['open_url'], 'qiita.com');
  });

  for (final noApp in [false, true]) {
    test('${noApp ? "アプリ無し" : "アイドル"}への遷移で保存し、重複終了しない', () async {
      await recording.startNewActivity('Code', null, true);
      final initialWrites = source.saved.length;
      await recording.startNewActivity(
          noApp ? 'No active application' : 'Code', null, noApp);
      expect(source.saved.length, initialWrites + 1);
      await recording.dispose();
      expect(source.saved.length, initialWrites + 1);
    });
  }

  test('保存失敗を呼出元に伝え、復旧後に保存を再試行できる', () async {
    await recording.startNewActivity('Code', null, true);
    source.saveError = const FileSystemException('test failure');
    await expectLater(recording.startNewActivity('iTerm2', null, true),
        throwsA(isA<ActivityError>()
            .having((e) => e.type, 'type', ErrorType.fileAccess)));
    source.saveError = null;
    await recording.startNewActivity('iTerm2', null, true);
    expect(source.saved.last.appName, 'Code');
  });

  test('月・年をまたぐ期間では両端を含み、範囲外の日を除く', () async {
    final before = record('Outside', DateTime(2025, 12, 30, 9), 10);
    final first = record('Code', DateTime(2025, 12, 31, 9), 30);
    final last = record('iTerm2', DateTime(2026, 1, 1, 9), 45);
    final after = record('Outside', DateTime(2026, 1, 2, 9), 10);
    source.months['2025-12'] = MonthlyActivity(year: 2025, month: 12, records: [
      DailyActivity(date: DateTime(2025, 12, 30), activities: [before]),
      DailyActivity(date: DateTime(2025, 12, 31), activities: [first]),
    ]);
    source.months['2026-1'] = MonthlyActivity(year: 2026, month: 1, records: [
      DailyActivity(date: DateTime(2026, 1, 1), activities: [last]),
      DailyActivity(date: DateTime(2026, 1, 2), activities: [after]),
    ]);
    expect(
        await recording.getActivitiesByDateRange(
            DateTime(2025, 12, 31), DateTime(2026, 1, 1)),
        [first, last]);
    expect(source.requested, ['2025-12', '2026-1']);
    source.requested.clear();
    expect(
        await recording.getActivitiesByDateRange(
            DateTime(2026, 1, 2), DateTime(2026, 1, 1)),
        isEmpty);
    expect(source.requested, isEmpty);
  });

  test('存在しない月と記録前の終了は空として扱う', () async {
    expect(await recording.getMonthlyActivity(2026, 2), isNull);
    expect(
        await recording.getActivitiesByDateRange(
            DateTime(2026, 2), DateTime(2026, 2, 28)),
        isEmpty);
    await recording.dispose();
    expect(source.saved, isEmpty);
  });

  group('作業時間の集計', () {
    late Directory directory;
    late FakeActivityRepository repository;
    late MemorySettingsRepository settings;
    late ActivityService service;
    setUp(() async {
      directory =
          await Directory.systemTemp.createTemp('activity-service-test-');
      repository = FakeActivityRepository()..active = false;
      settings = MemorySettingsRepository(directory);
      service = ActivityService(repository, recording, settings);
    });
    tearDown(() async => directory.delete(recursive: true));

    void seed(DateTime day) {
      source.months['${day.year}-${day.month}'] =
          MonthlyActivity(year: day.year, month: day.month, records: [
        DailyActivity(
            date: DateTime(day.year, day.month, day.day),
            activities: [
              record('Code', day, 30),
              record('Code', day.add(const Duration(hours: 1)), 15),
              record('Google Chrome', day, 20, domain: 'github.com'),
              record('Google Chrome', day, 10, domain: 'example.com'),
              record('Safari', day, 5),
            ]),
      ]);
    }

    test('ChromeのURL取得に失敗しても他アプリの記録と集計を続ける', () async {
      const error = ActivityError(
        message: 'ChromeのURLを取得できませんでした。',
        type: ErrorType.permissionDenied,
      );
      repository
        ..active = true
        ..chromeError = error;
      final now = DateTime.now();
      seed(DateTime(now.year, now.month, now.day));

      final activity = await service.getCurrentActivity();
      expect(activity.chromeUrl, '');
      expect(activity.chromeUrlError, same(error));
      expect(activity.todayWorkDuration, const Duration(minutes: 65));
      expect(source.saved.single.appName, 'Code');
      repository.app = 'Slack';
      await service.getCurrentActivity();
      expect(source.saved.last.appName, 'Code');
      expect(source.saved.last.details, isNot(contains('open_url')));

      repository.chromeError = null;
      expect((await service.getCurrentActivity()).chromeUrlError, isNull);
      await service.dispose();
    });

    test('URL取得失敗時もChromeのURLを空文字で保存し監視対象に数えない', () async {
      repository
        ..app = 'Google Chrome'
        ..active = true
        ..chromeError = const ActivityError(
          message: 'ChromeのURLを取得できませんでした。',
          type: ErrorType.permissionDenied,
        );
      await service.getCurrentActivity();
      expect(source.saved.single.details['open_url'], '');
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day);
      source.months['${now.year}-${now.month}'] = MonthlyActivity(
        year: now.year,
        month: now.month,
        records: [
          DailyActivity(
            date: day,
            activities: [
              record('Google Chrome', day, 10, domain: ''),
              record('Code', day, 5),
            ],
          ),
        ],
      );
      final activity = await service.getCurrentActivity();
      expect(activity.todayTotalDuration, const Duration(minutes: 15));
      expect(activity.todayWorkDuration, const Duration(minutes: 5));
      expect(activity.appDurations.containsKey('Google Chrome'), isFalse);
      expect(activity.chromeDomainDurations, isEmpty);
      await service.dispose();
    });

    test('設定読込に失敗しても記録を保存しエラーを呼出元へ伝える', () async {
      const error = ActivityError(
        message: '設定を読み込めませんでした。',
        type: ErrorType.dataCorruption,
      );
      repository.active = true;
      settings.loadError = error;
      await expectLater(service.getCurrentActivity(), throwsA(same(error)));
      expect(source.saved.single.appName, 'Code');
      repository.app = 'Slack';
      await expectLater(service.getCurrentActivity(), throwsA(same(error)));
      expect(source.saved.last.appName, 'Code');
      settings.loadError = null;
      expect((await service.getCurrentActivity()).appName, 'Slack');
      await service.dispose();
    });

    test('URL取得のActivityError以外は隠さず呼出元へ伝える', () async {
      final error = StateError('unexpected failure');
      repository.chromeError = error;
      await expectLater(service.getCurrentActivity(), throwsA(same(error)));
      expect(source.saved, isEmpty);
    });

    test('本日の全時間と監視対象・ドメイン時間を分けて集計する', () async {
      final now = DateTime.now();
      seed(DateTime(now.year, now.month, now.day));
      final activity = await service.getCurrentActivity();
      expect(activity.appName, 'Code');
      expect(activity.isUserActive, isFalse);
      expect(activity.todayTotalDuration, const Duration(minutes: 80));
      expect(activity.todayWorkDuration, const Duration(minutes: 65));
      expect(activity.appDurations, {
        'Code': const Duration(minutes: 45),
        'Google Chrome': const Duration(minutes: 20)
      });
      expect(activity.allAppDurations['Safari'], const Duration(minutes: 5));
      expect(activity.chromeDomainDurations,
          {'github.com': const Duration(minutes: 20)});
      await service.dispose();
    });

    test('期間集計で対象外のアプリ・Chromeドメインを除く', () async {
      seed(DateTime(2026, 1, 1));
      final result = await service.getWorkDurationsByDateRange(
          DateTime(2026, 1, 1), DateTime(2026, 1, 1));
      expect(result.appDurations, {
        'Code': const Duration(minutes: 45),
        'Google Chrome': const Duration(minutes: 20)
      });
      expect(
          result.domainDurations, {'github.com': const Duration(minutes: 20)});
    });

    test('記録がないときは全ての集計が空になる', () async {
      final activity = await service.getCurrentActivity();
      expect(activity.todayWorkDuration, Duration.zero);
      expect(activity.todayTotalDuration, Duration.zero);
      expect(activity.appDurations, isEmpty);
      final result = await service.getWorkDurationsByDateRange(
          DateTime(2026), DateTime(2026, 1, 1));
      expect(result.appDurations, isEmpty);
      expect(result.domainDurations, isEmpty);
      expect(result.allAppDurations, isEmpty);
    });
  });
}
