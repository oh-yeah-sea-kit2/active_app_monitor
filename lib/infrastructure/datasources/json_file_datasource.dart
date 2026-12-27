import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as path;
import 'base_file_datasource.dart';
import '../errors/activity_error_handler.dart';
import 'package:active_app_monitor/domain/entities/daily_activity.dart';
import 'package:active_app_monitor/domain/entities/monthly_activity.dart';
import 'package:active_app_monitor/domain/entities/activity_record.dart';

typedef FileReader = Future<String> Function(File file);

class JsonFileDataSource extends BaseFileDataSource {
  final FileReader _readFile;
  // Three decoded months cover current monitoring and recent-history settings.
  // Reading years of history must not retain every decoded month indefinitely.
  static const _maxCachedMonths = 3;
  final _cache = <String, _CachedMonth>{};
  Future<void> _saveQueue = Future.value();

  JsonFileDataSource({FileReader? readFile})
      : _readFile = readFile ?? ((file) => file.readAsString());

  Future<File> _getMonthlyFile(int year, int month) async {
    final dir = await appDir;
    final activitiesDir = Directory(path.join(dir.path, 'activities'));
    if (!await activitiesDir.exists()) {
      await activitiesDir.create(recursive: true);
    }
    return File(path.join(activitiesDir.path,
        '${year}_${month.toString().padLeft(2, '0')}.json'));
  }

  Future<void> saveActivity(ActivityRecord record, DateTime date) {
    final save = _saveQueue.then((_) => withActivityErrors(
        'アクティビティを保存できませんでした。', () => _saveActivity(record, date)));
    // The caller still receives the failure, while later writes can recover.
    _saveQueue = save.then<void>((_) {}, onError: (Object error) {});
    return save;
  }

  Future<void> _saveActivity(ActivityRecord record, DateTime date) async {
    final file = await _getMonthlyFile(date.year, date.month);
    // Readers receive defensive copies. Publish a new snapshot only after the
    // complete file has reached disk; a failed write must not poison the cache.
    final monthly = await getMonthlyActivity(date.year, date.month) ??
        MonthlyActivity(year: date.year, month: date.month, records: []);
    final day = DateTime(date.year, date.month, date.day);
    final dailyIndex = monthly.records.indexWhere((daily) =>
        daily.date.year == day.year &&
        daily.date.month == day.month &&
        daily.date.day == day.day);
    if (dailyIndex < 0) {
      monthly.records.add(DailyActivity(date: date, activities: [record]));
    } else {
      final activities = monthly.records[dailyIndex].activities;
      if (activities.isNotEmpty &&
          activities.last.appName == record.appName &&
          _isSameActivityContext(activities.last, record)) {
        final last = activities.last;
        activities[activities.length - 1] = ActivityRecord(
          appName: last.appName,
          startTime: last.startTime,
          endTime: record.endTime,
          details: record.details,
        );
      } else {
        activities.add(record);
      }
    }

    final temporaryFile = File('${file.path}.tmp');
    try {
      await temporaryFile.writeAsString(json.encode(monthly.toJson()),
          flush: true);
      await temporaryFile.rename(file.path);
      _remember(file.path, monthly, await file.stat());
    } finally {
      // Do not delete a directory on write failure.
      if (await temporaryFile.exists()) await temporaryFile.delete();
    }
  }

  bool _isSameActivityContext(ActivityRecord last, ActivityRecord current) {
    final lastIsActive = last.details['is_active'] as bool? ?? true;
    final currentIsActive = current.details['is_active'] as bool? ?? true;
    if (lastIsActive != currentIsActive) return false;
    if (last.appName == 'Google Chrome') {
      return last.details['open_url'] == current.details['open_url'];
    }
    return true;
  }

  Future<MonthlyActivity?> getMonthlyActivity(int year, int month) =>
      withActivityErrors('アクティビティを読み込めませんでした。', () async {
        final file = await _getMonthlyFile(year, month);
        final stat = await file.stat();
        final cached = _cache.remove(file.path);
        if (stat.type == FileSystemEntityType.notFound) return null;
        if (cached != null && cached.matches(stat)) {
          _cache[file.path] = cached;
          return _copyMonth(cached.activity);
        }
        // Parse failures propagate and are never cached as an empty month.
        final contents = await _readFile(file);
        final monthly = decodeActivityData(
          () => MonthlyActivity.fromJson(json.decode(contents)),
          'アクティビティを読み込めませんでした。',
        );
        return _remember(file.path, monthly, stat);
      });

  MonthlyActivity _remember(
      String key, MonthlyActivity monthly, FileStat stat) {
    final snapshot = MonthlyActivity(
      year: monthly.year,
      month: monthly.month,
      records: List.unmodifiable([
        for (final daily in monthly.records)
          DailyActivity(
            date: daily.date,
            activities: List.unmodifiable([
              for (final record in daily.activities)
                ActivityRecord(
                  appName: record.appName,
                  startTime: record.startTime,
                  endTime: record.endTime,
                  details:
                      _readOnlyJson(record.details) as Map<String, dynamic>,
                ),
            ]),
          ),
      ]),
    );
    _cache.remove(key);
    _cache[key] = _CachedMonth(snapshot, stat);
    while (_cache.length > _maxCachedMonths) {
      _cache.remove(_cache.keys.first);
    }
    return _copyMonth(snapshot);
  }

  MonthlyActivity _copyMonth(MonthlyActivity monthly) => MonthlyActivity(
        year: monthly.year,
        month: monthly.month,
        records: [
          for (final daily in monthly.records)
            DailyActivity(date: daily.date, activities: [
              for (final record in daily.activities)
                ActivityRecord(
                  appName: record.appName,
                  startTime: record.startTime,
                  endTime: record.endTime,
                  details: _copyJson(record.details) as Map<String, dynamic>,
                ),
            ]),
        ],
      );

  Object? _copyJson(Object? value) {
    if (value is Map<String, dynamic>) {
      return value.map((key, nested) => MapEntry(key, _copyJson(nested)));
    }
    if (value is List) return value.map(_copyJson).toList();
    return value;
  }

  Object? _readOnlyJson(Object? value) {
    if (value is Map<String, dynamic>) {
      return Map<String, dynamic>.unmodifiable(
          value.map((key, nested) => MapEntry(key, _readOnlyJson(nested))));
    }
    if (value is List) {
      return List<Object?>.unmodifiable(value.map(_readOnlyJson));
    }
    return value;
  }
}

class _CachedMonth {
  final MonthlyActivity activity;
  final FileStat stat;
  _CachedMonth(this.activity, this.stat);

  bool matches(FileStat other) =>
      stat.type == other.type &&
      stat.modified == other.modified &&
      stat.changed == other.changed &&
      stat.size == other.size;
}
