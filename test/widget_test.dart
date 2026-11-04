import 'dart:io';
import 'package:active_app_monitor/application/services/activity_recording_service.dart';
import 'package:active_app_monitor/application/services/activity_service.dart';
import 'package:active_app_monitor/domain/entities/app_activity.dart';
import 'package:active_app_monitor/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fixtures.dart';

class DisplayActivityService extends ActivityService {
  int polls = 0;
  DisplayActivityService(
      super.repository, super.recordingService, super.settingsRepository);
  @override
  Future<AppActivity> getCurrentActivity() async {
    polls++;
    return AppActivity(
        appName: 'Code',
        chromeUrl: '',
        isUserActive: true,
        timestamp: DateTime(2026),
        todayWorkDuration: const Duration(minutes: 30),
        todayTotalDuration: const Duration(hours: 1),
        appDurations: {'Code': const Duration(minutes: 30)},
        allAppDurations: {'Code': const Duration(hours: 1)});
  }
}

void main() {
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('activity-widget-test-');
  });
  tearDown(() async => directory.delete(recursive: true));

  testWidgets('監視の初回取得・更新・レポート遷移・終了時の停止', (tester) async {
    final service = DisplayActivityService(
        FakeActivityRepository(),
        ActivityRecordingService(MemoryActivitySource()),
        MemorySettingsRepository(directory));
    await tester.pumpWidget(MyApp(activityService: service));
    expect(find.text('Active App Monitor'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(service.polls, 1);
    expect(find.text('現在のアプリ'), findsOneWidget);
    expect(find.text('アクティブ'), findsOneWidget);
    expect(find.text('監視対象の作業時間'), findsOneWidget);
    expect(find.text('30分'), findsWidgets);
    await tester.tap(find.byIcon(Icons.bar_chart));
    await tester.pumpAndSettle();
    expect(find.text('作業時間レポート'), findsOneWidget);
    expect(find.text('期間を選択'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Active App Monitor'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(service.polls, greaterThanOrEqualTo(2));
    await tester.pumpWidget(const SizedBox.shrink());
    final stoppedAt = service.polls;
    await tester.pump(const Duration(seconds: 4));
    expect(service.polls, stoppedAt);
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
