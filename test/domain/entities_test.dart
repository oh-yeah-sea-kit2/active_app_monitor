import 'dart:convert';

import 'package:active_app_monitor/domain/entities/activity_record.dart';
import 'package:active_app_monitor/domain/entities/app_activity.dart';
import 'package:active_app_monitor/domain/entities/daily_activity.dart';
import 'package:active_app_monitor/domain/entities/monitor_settings.dart';
import 'package:active_app_monitor/domain/entities/monthly_activity.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';

void main() {
  test('記録の日時・アプリ・詳細がJSON往復で保持される', () {
    final original = record('Google Chrome', DateTime.utc(2025, 12, 31, 23), 90,
        domain: 'github.com', active: false);
    final restored =
        ActivityRecord.fromJson(jsonDecode(jsonEncode(original.toJson())));
    expect(restored.appName, 'Google Chrome');
    expect(restored.startTime, DateTime.utc(2025, 12, 31, 23));
    expect(restored.endTime, DateTime.utc(2026, 1, 1, 0, 30));
    expect(restored.details, {'open_url': 'github.com', 'is_active': false});
  });

  test('日次・月次の入れ子と空の日をJSON往復できる', () {
    final original = MonthlyActivity(year: 2026, month: 1, records: [
      DailyActivity(date: DateTime(2026, 1, 1, 12), activities: [
        record('Code', DateTime(2026, 1, 1, 9), 30),
        record('iTerm2', DateTime(2026, 1, 1, 10), 15),
      ]),
      DailyActivity(date: DateTime(2026, 1, 2), activities: []),
    ]);
    final restored =
        MonthlyActivity.fromJson(jsonDecode(jsonEncode(original.toJson())));
    expect(restored.year, 2026);
    expect(restored.month, 1);
    expect(restored.records.first.date, DateTime(2026, 1, 1));
    expect(restored.records.first.activities.map((r) => r.appName),
        ['Code', 'iTerm2']);
    expect(restored.records.last.activities, isEmpty);
    expect(restored.toJson(), original.toJson());
  });

  group('監視設定', () {
    test('既定のアプリ・ドメインを読み出せる', () {
      final settings = MonitorSettings.defaultSettings();
      expect(settings.targetApps.map((a) => a.name),
          ['Code', 'Cursor', 'Slack', 'Google Chrome', 'iTerm2']);
      expect(settings.isTargetApp('Code'), isTrue);
      expect(settings.isTargetApp('Safari'), isFalse);
      expect(settings.isTargetDomain('github.com'), isTrue);
      expect(settings.isTargetDomain('https://docs.github.com/path'), isTrue);
      expect(
          settings.isTargetDomain('https://example.com/github.com'), isFalse);
      expect(settings.isTargetDomain('example.com'), isFalse);
    });

    test('追加・重複追加・更新・削除で元の設定を変えない', () {
      final original =
          MonitorSettings(targetApps: [AppMonitorSetting(name: 'Code')]);
      final added = original.addApp('Google Chrome');
      expect(original.targetApps.length, 1);
      expect(identical(added.addApp('Code'), added), isTrue);
      final updated =
          added.updateApp(AppMonitorSetting(name: 'Google Chrome', details: {
        'target_domains': ['example.com']
      }));
      expect(added.isTargetDomain('example.com'), isFalse);
      expect(updated.isTargetDomain('https://example.com'), isTrue);
      expect(updated.removeApp('Code').targetApps.map((a) => a.name),
          ['Google Chrome']);
      expect(updated.isTargetApp('Code'), isTrue);
      expect(original.isTargetDomain('github.com'), isFalse);
    });

    test('詳細の省略とドメインのコピー・JSON往復', () {
      final chrome = AppMonitorSetting.fromJson({'name': 'Google Chrome'});
      expect(chrome.targetDomains, isEmpty);
      final configured =
          AppMonitorSetting(name: 'Google Chrome', details: {'other': true})
              .copyWithDomains(['github.com']);
      expect(configured.details['other'], isTrue);
      expect(configured.targetDomains, ['github.com']);
      final other = AppMonitorSetting(name: 'Code');
      expect(other.targetDomains, isEmpty);
      expect(identical(other.copyWithDomains(['ignored']), other), isTrue);
      final settings = MonitorSettings(targetApps: [configured, other]);
      expect(
          MonitorSettings.fromJson(jsonDecode(jsonEncode(settings.toJson())))
              .toJson(),
          settings.toJson());
    });
  });

  test('作業時間は未集計・分・時間・24時間超を表示できる', () {
    final empty = AppActivity(
        appName: 'Code',
        chromeUrl: '',
        isUserActive: true,
        timestamp: DateTime(2026));
    expect(empty.formattedWorkDuration, '0時間0分');
    expect(empty.formattedTotalDuration, '0時間0分');
    expect(empty.formatDuration(Duration.zero), '0分');
    expect(empty.formatDuration(const Duration(seconds: 59)), '0分');
    expect(empty.formatDuration(const Duration(minutes: 59)), '59分');
    expect(
        empty.formatDuration(const Duration(hours: 25, minutes: 1)), '25時間1分');
    final activity = AppActivity(
        appName: 'Code',
        chromeUrl: '',
        isUserActive: true,
        timestamp: DateTime(2026),
        todayWorkDuration: const Duration(hours: 1, minutes: 2),
        todayTotalDuration: const Duration(minutes: 5));
    expect(activity.formattedWorkDuration, '1時間2分');
    expect(activity.formattedTotalDuration, '5分');
  });
}
