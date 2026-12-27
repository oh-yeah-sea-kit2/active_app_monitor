import 'dart:convert';
import 'dart:io';
import 'package:active_app_monitor/application/services/activity_recording_service.dart';
import 'package:active_app_monitor/domain/entities/daily_activity.dart';
import 'package:active_app_monitor/domain/entities/monthly_activity.dart';
import 'package:active_app_monitor/infrastructure/datasources/json_file_datasource.dart';
import 'package:active_app_monitor/domain/entities/activity_error.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/fixtures.dart';

class CountingSource extends JsonFileDataSource {
  final Directory directory;
  CountingSource(this.directory, FileReader reader) : super(readFile: reader);
  @override
  Future<Directory> get appDir async => directory;
}

void main() {
  late Directory directory;
  late CountingSource source;
  late int reads;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('monthly-cache-test-');
    await Directory('${directory.path}/activities').create();
    reads = 0;
    source = CountingSource(directory, (file) {
      reads++;
      return file.readAsString();
    });
  });
  tearDown(() async => directory.delete(recursive: true));

  Future<File> seed(int month, {String app = 'Code'}) async {
    final day = DateTime(2026, month, 1);
    final file = File(
        '${directory.path}/activities/2026_${month.toString().padLeft(2, '0')}.json');
    await file.writeAsString(
        jsonEncode(MonthlyActivity(year: 2026, month: month, records: [
          DailyActivity(date: day, activities: [record(app, day, 1)]),
        ]).toJson()),
        flush: true);
    return file;
  }

  test('同じ月の繰り返し参照は1回だけ読み出す', () async {
    await seed(1);
    final first = await source.getMonthlyActivity(2026, 1);
    for (var i = 0; i < 10; i++) {
      expect((await source.getMonthlyActivity(2026, 1))!.toJson(),
          first!.toJson());
    }
    expect(reads, 1);
  });
  test('保持は3か月までで、最近参照した月を残す', () async {
    for (var month = 1; month <= 4; month++) {
      await seed(month);
    }
    for (final month in [1, 2, 3, 1, 4, 1, 2]) {
      await source.getMonthlyActivity(2026, month);
    }
    expect(reads, 5);
  });
  test('他インスタンスによる上書きは次の参照へ反映する', () async {
    await seed(1);
    await source.getMonthlyActivity(2026, 1);
    final other = TemporaryActivitySource(directory);
    final day = DateTime(2026, 1, 2);
    await other.saveActivity(record('External Editor', day, 5), day);
    final updated = await source.getMonthlyActivity(2026, 1);
    expect(updated!.records.last.activities.single.appName, 'External Editor');
    expect(reads, 2);
  });
  test('削除を空として扱い、ファイルが再出現したら読み直す', () async {
    final file = await seed(1);
    await source.getMonthlyActivity(2026, 1);
    await file.delete();
    expect(await source.getMonthlyActivity(2026, 1), isNull);
    await seed(1, app: 'Replacement');
    expect(
        (await source.getMonthlyActivity(2026, 1))!
            .records
            .single
            .activities
            .single
            .appName,
        'Replacement');
    expect(reads, 2);
  });
  test('返却値の変更でキャッシュを汚せない', () async {
    await seed(1);
    final monthly = (await source.getMonthlyActivity(2026, 1))!;
    monthly.records.single.activities.single.details['is_active'] = false;
    monthly.records.single.activities.clear();
    monthly.records.clear();
    expect(
        (await source.getMonthlyActivity(2026, 1))!
            .records
            .single
            .activities
            .length,
        1);
    expect(
        (await source.getMonthlyActivity(2026, 1))!
            .records
            .single
            .activities
            .single
            .details['is_active'],
        isTrue);
  });
  test('保存直後の参照はディスクを読み直さず最新の値を返す', () async {
    await seed(1);
    await source.getMonthlyActivity(2026, 1);
    final day = DateTime(2026, 1, 2);
    await source.saveActivity(record('iTerm2', day, 5), day);
    expect(
        (await source.getMonthlyActivity(2026, 1))!
            .records
            .last
            .activities
            .single
            .appName,
        'iTerm2');
    expect(reads, 1);
    final fresh =
        await TemporaryActivitySource(directory).getMonthlyActivity(2026, 1);
    expect(fresh!.records.last.activities.single.appName, 'iTerm2');
  });
  test('同時に20件保存しても成功した記録を失わない', () async {
    final day = DateTime(2026, 1, 1);
    await Future.wait([
      for (var i = 0; i < 20; i++)
        source.saveActivity(
            record('App$i', day.add(Duration(minutes: i)), 1), day),
    ]);
    final saved =
        (await TemporaryActivitySource(directory).getMonthlyActivity(2026, 1))!
            .records
            .single
            .activities;
    expect(saved.map((r) => r.appName), [for (var i = 0; i < 20; i++) 'App$i']);
    expect(await File('${directory.path}/activities/2026_01.json.tmp').exists(),
        isFalse);
  });
  test('保存失敗で原本・キャッシュを変えず、次の保存は復旧できる', () async {
    final file = await seed(1);
    final before = await file.readAsString();
    await source.getMonthlyActivity(2026, 1);
    final obstacle = await Directory('${file.path}.tmp').create();
    final day = DateTime(2026, 1, 2);
    await expectLater(source.saveActivity(record('Failed', day, 5), day),
        throwsA(isA<ActivityError>()
            .having((e) => e.type, 'type', ErrorType.fileAccess)));
    expect(await file.readAsString(), before);
    expect((await source.getMonthlyActivity(2026, 1))!.records.length, 1);
    await obstacle.delete();
    await source.saveActivity(record('Recovered', day, 5), day);
    expect(
        (await source.getMonthlyActivity(2026, 1))!
            .records
            .last
            .activities
            .single
            .appName,
        'Recovered');
  });
  test('外部破損を空の月としてキャッシュせず、修復後に再読込できる', () async {
    final file = await seed(1);
    await source.getMonthlyActivity(2026, 1);
    await file.writeAsString('{invalid');
    await expectLater(
        source.getMonthlyActivity(2026, 1), throwsA(isA<ActivityError>()
            .having((e) => e.type, 'type', ErrorType.dataCorruption)));
    await expectLater(
        source.saveActivity(
            record('Never written', DateTime(2026), 5), DateTime(2026)),
        throwsA(isA<ActivityError>()
            .having((e) => e.type, 'type', ErrorType.dataCorruption)));
    expect(await file.readAsString(), '{invalid');
    await seed(1, app: 'Repaired');
    expect(
        (await source.getMonthlyActivity(2026, 1))!
            .records
            .single
            .activities
            .single
            .appName,
        'Repaired');
  });
  test('時刻つきの日付範囲でも開始日と終了日の全記録を含む', () async {
    await seed(1);
    final recording = ActivityRecordingService(source);
    final result = await recording.getActivitiesByDateRange(
        DateTime(2026, 1, 1, 12), DateTime(2026, 1, 1, 18));
    expect(result.length, 1);
    expect(result.single.appName, 'Code');
  });
  test('streamは必要な月だけを参照し、同じ結果をリストAPIでも返す', () async {
    await seed(1);
    await seed(2);
    await seed(3);
    final recording = ActivityRecordingService(source);
    final stream = recording.streamActivitiesByDateRange(
        DateTime(2026, 1, 15), DateTime(2026, 2, 1));
    expect(reads, 0);
    final result = await stream.toList();
    expect(result.length, 1);
    expect(result.single.startTime, DateTime(2026, 2, 1));
    expect(reads, 2);
    expect(
        (await recording.getActivitiesByDateRange(
                DateTime(2026, 1, 15), DateTime(2026, 2, 1)))
            .map((r) => r.toJson()),
        result.map((r) => r.toJson()));
    expect(reads, 2);
  });
}
