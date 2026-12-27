import 'package:active_app_monitor/infrastructure/datasources/json_file_datasource.dart';
import 'package:active_app_monitor/domain/entities/activity_record.dart';
import 'package:active_app_monitor/domain/entities/monthly_activity.dart';
import 'dart:async';
import '../../infrastructure/errors/activity_error_handler.dart';

class ActivityRecordingService {
  final JsonFileDataSource _dataSource;
  DateTime? _currentActivityStartTime;
  String? _currentAppName;
  String? _currentChromeUrl;
  ActivityRecord? _pendingRecord;
  bool _pendingEndsActivity = false;

  ActivityRecordingService(this._dataSource);

  Future<void> startNewActivity(
      String appName, String? chromeUrl, bool isUserActive) async {
    // Retry the exact failed record before changing its app, time or state.
    if (_pendingRecord != null) await _saveCurrentActivity();
    final now = DateTime.now();

    // 非アクティブになった時
    if (!isUserActive || appName == "No active application") {
      if (_currentActivityStartTime != null && _currentAppName != null) {
        await _saveCurrentActivity(endTime: now, endsActivity: true);
      }
      return;
    }

    // 非アクティブ→アクティブの遷移時
    if (_currentActivityStartTime == null) {
      _currentActivityStartTime = now;
      _currentAppName = appName;
      _currentChromeUrl = chromeUrl;
      await _saveCurrentActivity(endTime: now);
      return;
    }

    // アプリ切り替え時
    if (_currentAppName != appName ||
        (_currentAppName == 'Google Chrome' &&
            _currentChromeUrl != chromeUrl)) {
      await _saveCurrentActivity(endTime: now);
      _currentActivityStartTime = now;
      _currentAppName = appName;
      _currentChromeUrl = chromeUrl;
    }
  }

  Future<void> _saveCurrentActivity({
    DateTime? endTime,
    bool endsActivity = false,
  }) async {
    if (_currentActivityStartTime == null || _currentAppName == null) return;

    if (_pendingRecord == null) {
      _pendingRecord = ActivityRecord(
        appName: _currentAppName!,
        startTime: _currentActivityStartTime!,
        endTime: endTime ?? DateTime.now(),
        details: {
          'is_active': !endsActivity,
          if (_currentAppName == 'Google Chrome' && _currentChromeUrl != null)
            'open_url': _currentChromeUrl,
        },
      );
      _pendingEndsActivity = endsActivity;
    }

    final record = _pendingRecord!;
    await withActivityErrors(
      'アクティビティを保存できませんでした。',
      () => _dataSource.saveActivity(record, record.startTime),
    );

    // 保存後、新しいアクティビティの開始時間を更新
    _currentActivityStartTime = record.endTime;
    _pendingRecord = null;
    if (_pendingEndsActivity) {
      _currentActivityStartTime = null;
      _currentAppName = null;
      _currentChromeUrl = null;
    }
  }

  Future<MonthlyActivity?> getMonthlyActivity(int year, int month) {
    return _dataSource.getMonthlyActivity(year, month);
  }

  Future<void> dispose() async {
    if (_pendingRecord != null) await _saveCurrentActivity();
    if (_currentActivityStartTime != null && _currentAppName != null) {
      await _saveCurrentActivity();
    }
  }

  Future<List<ActivityRecord>> getActivitiesByDateRange(
      DateTime start, DateTime end) {
    return streamActivitiesByDateRange(start, end).toList();
  }

  // Reports select calendar dates. Consume one month at a time rather than
  // retaining a second list containing every activity in a multi-year range.
  Stream<ActivityRecord> streamActivitiesByDateRange(
      DateTime start, DateTime end) async* {
    if (start.isAfter(end)) return;
    final startDay = DateTime(start.year, start.month, start.day);
    final endDay = DateTime(end.year, end.month, end.day);
    final endMonth = DateTime(end.year, end.month);
    for (var date = DateTime(start.year, start.month);
        !date.isAfter(endMonth);
        date = DateTime(date.year, date.month + 1)) {
      final monthlyActivity = await getMonthlyActivity(date.year, date.month);
      if (monthlyActivity != null) {
        for (final daily in monthlyActivity.records) {
          final day =
              DateTime(daily.date.year, daily.date.month, daily.date.day);
          if (!day.isBefore(startDay) && !day.isAfter(endDay)) {
            for (final activity in daily.activities) {
              yield activity;
            }
          }
        }
      }
    }
  }
}
