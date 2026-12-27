import 'dart:io';

import 'package:active_app_monitor/application/services/activity_recording_service.dart';
import 'package:active_app_monitor/domain/entities/activity_error.dart';
import 'package:active_app_monitor/domain/entities/activity_record.dart';
import 'package:active_app_monitor/domain/entities/monitor_settings.dart';
import 'package:active_app_monitor/infrastructure/datasources/json_file_datasource.dart';
import 'package:active_app_monitor/infrastructure/datasources/platform_channel_datasource.dart';
import 'package:active_app_monitor/infrastructure/errors/activity_error_handler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fixtures.dart';

class FailingReadSource extends JsonFileDataSource {
  final Directory directory;
  FailingReadSource(this.directory)
      : super(
          readFile: (_) async => throw const FileSystemException(
            'private file data',
            '/private/path',
            OSError('denied', 13),
          ),
        );
  @override
  Future<Directory> get appDir async => directory;
}

class AttemptedActivitySource extends MemoryActivitySource {
  final attempts = <ActivityRecord>[];
  @override
  Future<void> saveActivity(ActivityRecord record, DateTime date) {
    attempts.add(record);
    return super.saveActivity(record, date);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final corrupted = throwsA(
    isA<ActivityError>()
        .having((e) => e.type, 'type', ErrorType.dataCorruption)
        .having(
          (e) => e.suggestion,
          '復元先の案内',
          allOf(
            contains('書類フォルダ'),
            contains('active_app_monitor'),
            contains('settings.json'),
            contains('activities'),
            contains('原本は削除しない'),
            isNot(contains('/Users/')),
          ),
        ),
  );
  late Directory directory;
  setUp(() async {
    await Directory('tmp').create();
    directory = await Directory('tmp').createTemp('error-regression-');
  });
  tearDown(() => directory.delete(recursive: true));

  test('破損設定の読込失敗を隠さず原本を残す', () async {
    final file = File('${directory.path}/settings.json');
    await file.writeAsString('{invalid');
    await expectLater(
      TemporarySettingsSource(directory).getSettings(),
      corrupted,
    );
    expect(await file.readAsString(), '{invalid');
  });

  test('権限エラーをアプリ名・URL・操作中の値へ変換しない', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      PlatformChannelDataSource.platform,
      (_) async => throw PlatformException(code: 'PERMISSION_DENIED'),
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        PlatformChannelDataSource.platform,
        null,
      ),
    );
    final source = PlatformChannelDataSource();
    final denied = throwsA(
      isA<ActivityError>().having(
        (e) => e.type,
        'type',
        ErrorType.permissionDenied,
      ),
    );
    await expectLater(source.getActiveApp(), denied);
    await expectLater(source.getChromeURL(), denied);
    await expectLater(source.getLastActivity(), denied);
  });

  test('初回保存に失敗した同じアプリを再試行すると未保存区間を保存する', () async {
    final source = AttemptedActivitySource();
    final recording = ActivityRecordingService(source);
    source.saveError = const FileSystemException('write failure');
    await expectLater(
      recording.startNewActivity('Code', null, true),
      throwsA(
        isA<ActivityError>().having(
          (e) => e.type,
          'type',
          ErrorType.fileAccess,
        ),
      ),
    );
    final failed = source.attempts.single.toJson();
    source.saveError = null;
    await recording.startNewActivity('Code', null, true);
    expect(source.saved, hasLength(1));
    expect(source.saved.single.appName, 'Code');
    expect(source.saved.single.toJson(), failed);
  });

  test('正しいJSONでも設定・記録の形が違えば破損として原本を残す', () async {
    final settingsFile = File('${directory.path}/settings.json');
    for (final contents in ['null', '[]', '{}', '{"target_apps": 123}']) {
      await settingsFile.writeAsString(contents);
      await expectLater(
        TemporarySettingsSource(directory).getSettings(),
        corrupted,
      );
      expect(await settingsFile.readAsString(), contents);
    }
    await Directory('${directory.path}/activities').create();
    final monthlyFile = File('${directory.path}/activities/2026_01.json');
    await monthlyFile.writeAsString('{"year":2026,"month":1,"records":null}');
    final before = await monthlyFile.readAsString();
    final source = TemporaryActivitySource(directory);
    await expectLater(source.getMonthlyActivity(2026, 1), corrupted);
    await expectLater(
      source.saveActivity(record('Code', DateTime(2026), 1), DateTime(2026)),
      corrupted,
    );
    expect(await monthlyFile.readAsString(), before);
  });

  test('設定保存の失敗を伝え、障害の解消後に同じ設定を保存できる', () async {
    final settings = TemporarySettingsSource(directory);
    final obstacle = await Directory(
      '${directory.path}/settings.json',
    ).create();
    final changed = MonitorSettings.defaultSettings().addApp('Xcode');
    await expectLater(
      settings.saveSettings(changed),
      throwsA(
        isA<ActivityError>().having(
          (e) => e.type,
          'type',
          ErrorType.fileAccess,
        ),
      ),
    );
    await obstacle.delete();
    await settings.saveSettings(changed);
    expect((await settings.getSettings()).toJson(), changed.toJson());
  });

  test('ファイル読込の権限不足を伝え、機密をエラーへコピーしない', () async {
    final source = TemporaryActivitySource(directory);
    await source.saveActivity(
      record('Code', DateTime(2026), 1),
      DateTime(2026),
    );
    await expectLater(
      FailingReadSource(directory).getMonthlyActivity(2026, 1),
      throwsA(
        isA<ActivityError>()
            .having((e) => e.type, 'type', ErrorType.permissionDenied)
            .having(
              (e) => e.toString(),
              'redacted',
              isNot(contains('/private')),
            ),
      ),
    );
  });

  test('容量不足・ネットワーク・権限・未知の失敗を分け、原文を公開しない', () {
    final cases = <Object, ErrorType>{
      const FileSystemException('secret', '/private', OSError('secret', 28)):
          ErrorType.diskFull,
      const FileSystemException('secret', '/private', OSError('secret', 1)):
          ErrorType.permissionDenied,
      const SocketException('https://private.test/token'):
          ErrorType.networkError,
      PlatformException(
        code: 'CHROME_PERMISSION_DENIED',
        message: 'private url',
        details: 'secret',
      ): ErrorType.permissionDenied,
      PlatformException(code: 'OTHER', message: 'secret'): ErrorType.unknown,
      MissingPluginException('secret'): ErrorType.unknown,
    };
    for (final entry in cases.entries) {
      final error = activityError(entry.key, '処理に失敗しました。');
      expect(error.type, entry.value);
      expect(error.suggestion, isNotEmpty);
      expect(
        '${error.toString()} ${error.detail} ${error.suggestion}',
        isNot(
          anyOf(contains('secret'), contains('private'), contains('token')),
        ),
      );
    }
  });

  test('アイドルへの保存失敗を再試行後、同じアプリを新しい区間として記録する', () async {
    final source = AttemptedActivitySource();
    final recording = ActivityRecordingService(source);
    await recording.startNewActivity('Code', null, true);
    source.saveError = const FileSystemException('write failure');
    await expectLater(
      recording.startNewActivity('Code', null, false),
      throwsA(isA<ActivityError>()),
    );
    final failed = source.attempts.last.toJson();
    source.saveError = null;
    await recording.startNewActivity('Code', null, true);
    expect(source.saved[1].toJson(), failed);
    expect(source.saved[1].details['is_active'], isFalse);
    expect(source.saved[2].details['is_active'], isTrue);
    await recording.dispose();
    expect(source.saved.every((r) => !r.endTime.isBefore(r.startTime)), isTrue);
  });
}
