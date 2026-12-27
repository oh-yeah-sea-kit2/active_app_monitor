import 'dart:convert';
import 'dart:io';
import 'package:active_app_monitor/domain/entities/monitor_settings.dart';
import 'package:active_app_monitor/infrastructure/datasources/platform_channel_datasource.dart';
import 'package:active_app_monitor/infrastructure/repositories/activity_repository_impl.dart';
import 'package:active_app_monitor/infrastructure/repositories/settings_repository_impl.dart';
import 'package:flutter/services.dart';
import 'package:active_app_monitor/domain/entities/activity_error.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late TemporaryActivitySource activities;
  late TemporarySettingsSource settings;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('activity-files-test-');
    activities = TemporaryActivitySource(directory);
    settings = TemporarySettingsSource(directory);
  });
  tearDown(() async => directory.delete(recursive: true));

  test('初回設定を保存し、新しいインスタンスで変更後の設定を読み出す', () async {
    expect((await settings.getSettings()).toJson(),
        MonitorSettings.defaultSettings().toJson());
    expect(await File('${directory.path}/settings.json').exists(), isTrue);
    final changed = MonitorSettings.defaultSettings().addApp('Xcode');
    await settings.saveSettings(changed);
    expect((await TemporarySettingsSource(directory).getSettings()).toJson(),
        changed.toJson());
  });
  test('設定JSONが壊れていても原本を上書きしない', () async {
    final file = File('${directory.path}/settings.json');
    await file.writeAsString('{invalid');
    await expectLater(settings.getSettings(),
        throwsA(isA<ActivityError>()
            .having((e) => e.type, 'type', ErrorType.dataCorruption)));
    expect(await file.readAsString(), '{invalid');
  });
  test('未保存月はnull、日・月・年の別ファイルに記録を保存する', () async {
    expect(await activities.getMonthlyActivity(2025, 12), isNull);
    await activities.saveActivity(
        record('Code', DateTime(2025, 12, 31, 23), 10), DateTime(2025, 12, 31));
    await activities.saveActivity(
        record('iTerm2', DateTime(2026, 1, 1, 9), 20), DateTime(2026, 1, 1));
    await activities.saveActivity(
        record('Code', DateTime(2026, 1, 2, 9), 30), DateTime(2026, 1, 2));
    final fresh = TemporaryActivitySource(directory);
    expect(
        (await fresh.getMonthlyActivity(2025, 12))!
            .records
            .single
            .activities
            .single
            .appName,
        'Code');
    expect((await fresh.getMonthlyActivity(2026, 1))!.records.length, 2);
    expect(
        jsonDecode(await File('${directory.path}/activities/2026_01.json')
            .readAsString())['month'],
        1);
  });
  test('連続記録を結合し、アプリ・状態・ドメインの切替を分ける', () async {
    final day = DateTime(2026, 1, 1);
    await activities.saveActivity(record('Code', day, 10), day);
    await activities.saveActivity(
        record('Code', day.add(const Duration(minutes: 10)), 10), day);
    await activities.saveActivity(
        record('Code', day.add(const Duration(minutes: 20)), 10, active: false),
        day);
    await activities.saveActivity(
        record('Google Chrome', day.add(const Duration(minutes: 30)), 10,
            domain: 'github.com'),
        day);
    await activities.saveActivity(
        record('Google Chrome', day.add(const Duration(minutes: 40)), 10,
            domain: 'qiita.com'),
        day);
    final records = (await activities.getMonthlyActivity(2026, 1))!
        .records
        .single
        .activities;
    expect(records.length, 4);
    expect(records.first.startTime, day);
    expect(records.first.endTime, day.add(const Duration(minutes: 20)));
    expect(records[1].details['is_active'], isFalse);
    expect(records[2].details['open_url'], 'github.com');
    expect(records[3].details['open_url'], 'qiita.com');
  });
  test('破損した記録は読込・保存に失敗し、原本は残る', () async {
    await activities.getMonthlyActivity(2026, 1);
    final file = File('${directory.path}/activities/2026_01.json');
    await file.writeAsString('{invalid');
    await expectLater(
        activities.getMonthlyActivity(2026, 1), throwsA(isA<ActivityError>()
            .having((e) => e.type, 'type', ErrorType.dataCorruption)));
    await expectLater(
        activities.saveActivity(
            record('Code', DateTime(2026), 1), DateTime(2026)),
        throwsA(isA<ActivityError>()
            .having((e) => e.type, 'type', ErrorType.dataCorruption)));
    expect(await file.readAsString(), '{invalid');
  });
  test('設定リポジトリは設定・保存先・過去3か月のアプリとドメインを返す', () async {
    final repository = SettingsRepositoryImpl(settings, activities);
    final changed = MonitorSettings.defaultSettings().addApp('Xcode');
    await repository.saveSettings(changed);
    expect((await repository.getSettings()).toJson(), changed.toJson());
    expect(await repository.getAppDirectory(), directory);
    final now = DateTime.now();
    for (var i = 0; i < 4; i++) {
      final day = DateTime(now.year, now.month - i, 1);
      await activities.saveActivity(record('App$i', day, 10), day);
      await activities.saveActivity(
          record('Google Chrome', day, 10, domain: 'domain$i.test'), day);
    }
    expect(await repository.getUsedAppNames(),
        {'App0', 'App1', 'App2', 'Google Chrome'});
    expect(await repository.getUsedDomains(),
        {'domain0.test', 'domain1.test', 'domain2.test'});
  });
  group('ネイティブチャネル', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final source = PlatformChannelDataSource();
    tearDown(() => messenger.setMockMethodCallHandler(
        PlatformChannelDataSource.platform, null));
    test('アプリ・URL・経過秒をネイティブ側から受け取る', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(PlatformChannelDataSource.platform,
          (call) async {
        calls.add(call.method);
        return {
          'getActiveApp': 'Code',
          'getChromeURL': 'github.com',
          'getLastActivity': 12.5
        }[call.method];
      });
      expect(await source.getActiveApp(), 'Code');
      expect(await source.getChromeURL(), 'github.com');
      expect(await source.getLastActivity(), 12.5);
      expect(calls, ['getActiveApp', 'getChromeURL', 'getLastActivity']);
    });
    test('nullレスポンスでは既定値を返す', () async {
      messenger.setMockMethodCallHandler(
          PlatformChannelDataSource.platform, (_) async => null);
      expect(await source.getActiveApp(), 'Unknown');
      expect(await source.getChromeURL(), 'Not active');
      expect(await source.getLastActivity(), 0.0);
    });
    test('チャネル例外を処理する', () async {
      messenger.setMockMethodCallHandler(
          PlatformChannelDataSource.platform,
          (_) async =>
              throw PlatformException(code: 'test', message: 'unavailable'));
      final failure = throwsA(isA<ActivityError>()
          .having((e) => e.type, 'type', ErrorType.unknown));
      await expectLater(source.getActiveApp(), failure);
      await expectLater(source.getChromeURL(), failure);
      await expectLater(source.getLastActivity(), failure);
    });
    test('リポジトリは180秒未満だけを操作中と判定する', () async {
      var seconds = 179.9;
      messenger.setMockMethodCallHandler(PlatformChannelDataSource.platform,
          (call) async => call.method == 'getLastActivity' ? seconds : 'Code');
      final repository = ActivityRepositoryImpl(source);
      expect(await repository.getActiveApp(), 'Code');
      expect(await repository.getChromeURL(), 'Code');
      expect(await repository.getUserActivity(), isTrue);
      seconds = 180;
      expect(await repository.getUserActivity(), isFalse);
      seconds = 600;
      expect(await repository.getUserActivity(), isFalse);
    });
  });
}
