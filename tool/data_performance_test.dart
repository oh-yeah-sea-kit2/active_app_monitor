import 'dart:convert';
import 'dart:io';

import 'package:active_app_monitor/application/services/activity_recording_service.dart';
import 'package:active_app_monitor/application/services/activity_service.dart';
import 'package:active_app_monitor/domain/entities/daily_activity.dart';
import 'package:active_app_monitor/domain/entities/monthly_activity.dart';
import 'package:active_app_monitor/infrastructure/datasources/json_file_datasource.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/support/fixtures.dart';
import 'baseline_datasource.dart';

class MeasuredSource extends JsonFileDataSource {
  final Directory directory;
  MeasuredSource(this.directory, FileReader reader) : super(readFile: reader);
  @override
  Future<Directory> get appDir async => directory;
}

Future<Map<String, Object>> measure(String mode) async {
  final directory = await Directory.systemTemp.createTemp(
    'activity-benchmark-',
  );
  try {
    final activitiesDirectory = await Directory(
      '${directory.path}/activities',
    ).create();
    var bytes = 0;
    var totalRecords = 0;
    for (var month = 1; month <= 12; month++) {
      final count = month <= 4 ? 834 : 833;
      final daily = <DailyActivity>[];
      for (var day = 1; day <= 28; day++) {
        final records = [
          for (var i = day - 1; i < count; i += 28)
            record(
              'Code',
              DateTime(2025, month, day).add(Duration(minutes: i)),
              1,
            ),
        ];
        daily.add(
          DailyActivity(
            date: DateTime(2025, month, day),
            activities: records,
          ),
        );
      }
      totalRecords += count;
      final text = jsonEncode(
        MonthlyActivity(year: 2025, month: month, records: daily).toJson(),
      );
      bytes += utf8.encode(text).length;
      await File(
        '${activitiesDirectory.path}/2025_${month.toString().padLeft(2, '0')}.json',
      ).writeAsString(text);
    }
    var reads = 0;
    Future<String> reader(File file) {
      reads++;
      return file.readAsString();
    }

    final source = mode == 'baseline'
        ? BaselineDataSource(directory, reader)
        : MeasuredSource(directory, reader);
    final service = ActivityService(
      FakeActivityRepository(),
      ActivityRecordingService(source),
      MemorySettingsRepository(directory),
    );
    final rssBefore = ProcessInfo.currentRss;
    final yearly = Stopwatch()..start();
    final result = await service.getWorkDurationsByDateRange(
      DateTime(2025),
      DateTime(2025, 12, 31),
    );
    yearly.stop();
    expect(totalRecords, 10000);
    expect(result.appDurations['Code'], const Duration(minutes: 10000));
    final yearlyReads = reads;
    final yearRssDelta = ProcessInfo.currentRss - rssBefore;
    reads = 0;
    final repeated = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      await source.getMonthlyActivity(2025, 12);
    }
    repeated.stop();
    final repeatedReads = reads;
    reads = 0;
    final writes = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      final activity = record(
        i.isEven ? 'Code' : 'iTerm2',
        DateTime(2025, 12, 28, 18).add(Duration(minutes: i)),
        1,
      );
      await source.saveActivity(activity, activity.startTime);
    }
    writes.stop();
    final metrics = {
      'label': mode,
      'records': totalRecords,
      'json_bytes': bytes,
      'yearly_ms': yearly.elapsedMicroseconds / 1000,
      'yearly_reads': yearlyReads,
      'yearly_rss_delta_bytes': yearRssDelta,
      'repeated_100_ms': repeated.elapsedMicroseconds / 1000,
      'repeated_100_reads': repeatedReads,
      'writes_20_ms': writes.elapsedMicroseconds / 1000,
      'writes_20_reads': reads,
      'process_rss_bytes': ProcessInfo.currentRss,
    };
    final output = Directory('tmp/issue-5')..createSync(recursive: true);
    await File(
      '${output.path}/metrics-${metrics['label']}.json',
    ).writeAsString('${jsonEncode(metrics)}\n');
    // Structured output contains synthetic data only.
    // ignore: avoid_print
    print(jsonEncode(metrics));
    return metrics;
  } finally {
    await directory.delete(recursive: true);
  }
}

void main() {
  test('同じプロセスで旧データソースとキャッシュを比較する', () async {
    final baseline = await measure('baseline');
    final cached = await measure('cached');
    expect(baseline['yearly_reads'], 12);
    expect(cached['yearly_reads'], 12);
    expect(baseline['repeated_100_reads'], 100);
    expect(cached['repeated_100_reads'], 0);
    expect(baseline['writes_20_reads'], 20);
    expect(cached['writes_20_reads'], 0);
    await File('tmp/issue-5/metrics-paired.json')
        .writeAsString(jsonEncode({'baseline': baseline, 'cached': cached}));
  }, timeout: const Timeout(Duration(seconds: 60)));
}
