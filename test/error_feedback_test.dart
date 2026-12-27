import 'dart:async';
import 'dart:io';

import 'package:active_app_monitor/application/services/activity_recording_service.dart';
import 'package:active_app_monitor/application/services/activity_service.dart';
import 'package:active_app_monitor/domain/entities/activity_error.dart';
import 'package:active_app_monitor/domain/entities/app_activity.dart';
import 'package:active_app_monitor/domain/entities/monitor_settings.dart';
import 'package:active_app_monitor/main.dart';
import 'package:active_app_monitor/presentation/screens/settings_screen.dart';
import 'package:active_app_monitor/presentation/screens/work_duration_report_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fixtures.dart';

const failure = ActivityError(
  message: '設定を保存できませんでした。',
  type: ErrorType.fileAccess,
  suggestion: '保存先の読み書き権限を確認してから再試行してください。',
);

class FailingSettingsRepository extends MemorySettingsRepository {
  ActivityError? readError;
  ActivityError? saveError;
  ActivityError? directoryError;
  ActivityError? appHistoryError;
  ActivityError? domainHistoryError;
  int saveAttempts = 0;

  FailingSettingsRepository(super.directory);

  @override
  Future<MonitorSettings> getSettings() async {
    if (readError != null) throw readError!;
    return super.getSettings();
  }

  @override
  Future<void> saveSettings(MonitorSettings value) async {
    saveAttempts++;
    if (saveError != null) throw saveError!;
    await super.saveSettings(value);
  }

  @override
  Future<Directory> getAppDirectory() async {
    if (directoryError != null) throw directoryError!;
    return super.getAppDirectory();
  }

  @override
  Future<Set<String>> getUsedAppNames() async {
    if (appHistoryError != null) throw appHistoryError!;
    return super.getUsedAppNames();
  }

  @override
  Future<Set<String>> getUsedDomains() async {
    if (domainHistoryError != null) throw domainHistoryError!;
    return super.getUsedDomains();
  }
}

class FailingActivityService extends ActivityService {
  ActivityError? pollError;
  ActivityError? reportError;
  Completer<AppActivity>? pending;
  int polls = 0;
  int reports = 0;

  FailingActivityService(FailingSettingsRepository settings)
      : super(FakeActivityRepository(),
            ActivityRecordingService(MemoryActivitySource()), settings);

  @override
  Future<AppActivity> getCurrentActivity() async {
    polls++;
    if (pending != null) return pending!.future;
    if (pollError != null) throw pollError!;
    return super.getCurrentActivity();
  }

  @override
  Future<WorkDurationResult> getWorkDurationsByDateRange(
      DateTime start, DateTime end) async {
    reports++;
    if (reportError != null) throw reportError!;
    return super.getWorkDurationsByDateRange(start, end);
  }
}

void main() {
  late Directory directory;
  late FailingSettingsRepository settings;
  setUp(() async {
    await Directory('tmp').create();
    directory = await Directory('tmp').createTemp('error-feedback-');
    settings = FailingSettingsRepository(directory);
  });
  tearDown(() => directory.delete(recursive: true));

  Future<void> waitFor(WidgetTester tester, Finder finder,
      {bool present = true}) async {
    // SettingsScreen uses real filesystem Futures. Advancing the fake widget
    // clock alone cannot complete them; await the rendered state in real time.
    await tester.runAsync(() async {
      for (var frame = 0; frame < 100; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (finder.evaluate().isNotEmpty == present) return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      fail('画面の状態が切り替わりませんでした: $finder (present=$present)');
    });
    await tester.pumpAndSettle();
  }

  Future<void> showSettings(WidgetTester tester) async {
    await tester.pumpWidget(
        MaterialApp(home: SettingsScreen(settingsRepository: settings)));
    await waitFor(tester, settings.readError != null || settings.directoryError != null
        ? find.text(failure.message) : find.text('Code'));
  }

  testWidgets('監視エラーを表示し、次の周期で自動的に復旧する', (tester) async {
    final service = FailingActivityService(settings)..pollError = failure;
    await tester.pumpWidget(MyApp(activityService: service));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text(failure.message), findsOneWidget);
    expect(find.text('情報を取得できませんでした。次の更新時に再試行します。'), findsOneWidget);
    expect(find.textContaining(failure.suggestion!), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    service.pollError = null;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(service.polls, 2);
    expect(find.text('現在のアプリ'), findsOneWidget);
    expect(find.text(failure.message), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('監視エラーから再試行ボタンでも復旧する', (tester) async {
    final service = FailingActivityService(settings)..pollError = failure;
    await tester.pumpWidget(MyApp(activityService: service));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(service.polls, 1);
    service.pollError = null;
    await tester.tap(find.text('再試行'));
    await tester.pumpAndSettle();
    expect(service.polls, 2);
    expect(find.text('現在のアプリ'), findsOneWidget);
    expect(find.text(failure.message), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('URL取得失敗でもCodeを保存し、通常表示とエラーを併せて表示する', (tester) async {
    final repository = FakeActivityRepository()..chromeError = failure;
    final source = MemoryActivitySource();
    final service = ActivityService(
      repository,
      ActivityRecordingService(source),
      settings,
    );
    await tester.pumpWidget(MyApp(activityService: service));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(source.saved.single.appName, 'Code');
    expect(find.text('現在のアプリ'), findsOneWidget);
    expect(find.text('Code'), findsOneWidget);
    expect(find.text(failure.message), findsOneWidget);
    expect(find.textContaining(failure.suggestion!), findsOneWidget);
    expect(find.text('再試行'), findsOneWidget);

    repository.chromeError = null;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text(failure.message), findsNothing);
    expect(find.text('現在のアプリ'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await service.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('監視処理を重ねず、画面破棄後に結果が届いても描画しない', (tester) async {
    final pending = Completer<AppActivity>();
    final service = FailingActivityService(settings)..pending = pending;
    await tester.pumpWidget(MyApp(activityService: service));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 6));
    expect(service.polls, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(AppActivity(
        appName: 'Code',
        chromeUrl: '',
        isUserActive: true,
        timestamp: DateTime(2026)));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  for (final directoryFailure in [false, true]) {
    testWidgets('${directoryFailure ? "保存先" : "設定"}読込の失敗から再試行で復旧する',
        (tester) async {
      if (directoryFailure) {
        settings.directoryError = failure;
      } else {
        settings.readError = failure;
      }
      await showSettings(tester);
      expect(find.text(failure.message), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      settings.directoryError = null;
      settings.readError = null;
      await tester.tap(find.text('再試行'));
      await waitFor(tester, find.text('Code'));
      expect(find.text('Code'), findsOneWidget);
      expect(find.text(failure.message), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('レポート失敗を空集計として表示せず、再試行で復旧する', (tester) async {
    final service = FailingActivityService(settings)..reportError = failure;
    await tester.pumpWidget(
        MaterialApp(home: WorkDurationReportScreen(activityService: service)));
    await tester.pumpAndSettle();
    expect(find.text(failure.message), findsOneWidget);
    expect(find.text('取得できませんでした'), findsNWidgets(2));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Twitterで共有'))
            .onPressed,
        isNull);
    service.reportError = null;
    await tester.tap(find.text('再試行'));
    await tester.pumpAndSettle();
    expect(service.reports, 2);
    expect(find.text(failure.message), findsNothing);
    expect(find.text('取得できませんでした'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final retry in [false, true]) {
    testWidgets('アプリ追加失敗後に${retry ? "同じ入力で再試行する" : "閉じても入力を保持する"}',
        (tester) async {
      await showSettings(tester);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Xcode');
      settings.saveError = failure;
      await tester.tap(find.widgetWithText(TextButton, '追加'));
      await tester.pumpAndSettle();
      expect(find.text('エラーが発生しました'), findsOneWidget);
      expect(settings.settings.isTargetApp('Xcode'), isFalse);
      settings.saveError = null;
      await tester.tap(find.text(retry ? '再試行' : '閉じる'));
      if (retry) {
        await waitFor(tester, find.text('アプリを追加'), present: false);
        expect(settings.saveAttempts, 2);
        expect(settings.settings.isTargetApp('Xcode'), isTrue);
        expect(find.text('アプリを追加'), findsNothing);
      } else {
        await tester.pumpAndSettle();
        expect(settings.saveAttempts, 1);
        expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            'Xcode');
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('ドメイン追加の保存失敗後に同じ入力で再試行する', (tester) async {
    await showSettings(tester);
    await tester.tap(find.byIcon(Icons.add_circle));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'example.test');
    settings.saveError = failure;
    await tester.tap(find.widgetWithText(TextButton, '追加'));
    await tester.pumpAndSettle();
    expect(find.text('エラーが発生しました'), findsOneWidget);
    settings.saveError = null;
    await tester.tap(find.text('再試行'));
    await waitFor(tester, find.text('監視ドメインを追加'), present: false);
    expect(settings.saveAttempts, 2);
    expect(
        settings.settings.targetApps
            .firstWhere((a) => a.name == 'Google Chrome')
            .targetDomains,
        contains('example.test'));
    expect(find.text('監視ドメインを追加'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('アプリ削除の保存失敗を通知し、同じ削除を再試行する', (tester) async {
    await showSettings(tester);
    final tile = find.ancestor(
        of: find.text('Code'), matching: find.byType(ExpansionTile));
    await tester
        .tap(find.descendant(of: tile, matching: find.byIcon(Icons.delete)));
    await tester.pumpAndSettle();
    settings.saveError = failure;
    await tester.tap(find.text('削除'));
    await tester.pumpAndSettle();
    expect(find.text('エラーが発生しました'), findsOneWidget);
    expect(settings.settings.isTargetApp('Code'), isTrue);
    settings.saveError = null;
    await tester.tap(find.text('再試行'));
    await waitFor(tester, find.text('Code'), present: false);
    expect(settings.saveAttempts, 2);
    expect(settings.settings.isTargetApp('Code'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ドメイン削除の保存失敗を通知し、同じ削除を再試行する', (tester) async {
    await showSettings(tester);
    final tile = find.widgetWithText(ListTile, 'github.com');
    settings.saveError = failure;
    await tester
        .tap(find.descendant(of: tile, matching: find.byIcon(Icons.delete)));
    await tester.pumpAndSettle();
    expect(find.text('エラーが発生しました'), findsOneWidget);
    settings.saveError = null;
    await tester.tap(find.text('再試行'));
    await waitFor(tester, find.text('github.com'), present: false);
    expect(settings.saveAttempts, 2);
    expect(
        settings.settings.targetApps
            .firstWhere((a) => a.name == 'Google Chrome')
            .targetDomains,
        isNot(contains('github.com')));
    expect(tester.takeException(), isNull);
  });

  for (final domain in [false, true]) {
    testWidgets('${domain ? "ドメイン" : "アプリ"}履歴の読込失敗から再試行できる', (tester) async {
      settings.appHistoryError = domain ? null : failure;
      settings.domainHistoryError = domain ? failure : null;
      await showSettings(tester);
      await tester.tap(domain
          ? find.byIcon(Icons.add_circle)
          : find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text(failure.message), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      settings.appHistoryError = null;
      settings.domainHistoryError = null;
      await tester.tap(find.text('再試行'));
      await tester.pumpAndSettle();
      expect(find.text(failure.message), findsNothing);
      expect(find.byType(DropdownButton<String>), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
