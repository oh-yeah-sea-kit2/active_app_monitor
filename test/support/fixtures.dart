import 'dart:io';

import 'package:active_app_monitor/domain/entities/activity_record.dart';
import 'package:active_app_monitor/domain/entities/monitor_settings.dart';
import 'package:active_app_monitor/domain/entities/monthly_activity.dart';
import 'package:active_app_monitor/domain/repositories/activity_repository.dart';
import 'package:active_app_monitor/domain/repositories/settings_repository.dart';
import 'package:active_app_monitor/infrastructure/datasources/json_file_datasource.dart';
import 'package:active_app_monitor/infrastructure/datasources/settings_file_datasource.dart';

ActivityRecord record(String app, DateTime start, int minutes,
        {String? domain, bool active = true}) =>
    ActivityRecord(
      appName: app,
      startTime: start,
      endTime: start.add(Duration(minutes: minutes)),
      details: {'is_active': active, if (domain != null) 'open_url': domain},
    );

class TemporaryActivitySource extends JsonFileDataSource {
  final Directory directory;
  TemporaryActivitySource(this.directory);
  @override
  Future<Directory> get appDir async => directory;
}

class TemporarySettingsSource extends SettingsFileDataSource {
  final Directory directory;
  TemporarySettingsSource(this.directory);
  @override
  Future<Directory> get appDir async => directory;
}

class MemoryActivitySource extends JsonFileDataSource {
  final months = <String, MonthlyActivity>{};
  final saved = <ActivityRecord>[];
  final requested = <String>[];
  Object? saveError;

  @override
  Future<MonthlyActivity?> getMonthlyActivity(int year, int month) async {
    requested.add('$year-$month');
    return months['$year-$month'];
  }

  @override
  Future<void> saveActivity(ActivityRecord record, DateTime date) async {
    if (saveError != null) throw saveError!;
    saved.add(record);
  }
}

class FakeActivityRepository implements ActivityRepository {
  String app = 'Code';
  String url = 'Not active';
  bool active = true;
  Object? chromeError;
  @override
  Future<String> getActiveApp() async => app;
  @override
  Future<String> getChromeURL() async {
    if (chromeError != null) throw chromeError!;
    return url;
  }
  @override
  Future<bool> getUserActivity() async => active;
}

class MemorySettingsRepository implements SettingsRepository {
  MonitorSettings settings = MonitorSettings.defaultSettings();
  Object? loadError;
  final Directory directory;
  MemorySettingsRepository(this.directory);
  @override
  Future<MonitorSettings> getSettings() async {
    if (loadError != null) throw loadError!;
    return settings;
  }
  @override
  Future<void> saveSettings(MonitorSettings value) async => settings = value;
  @override
  Future<Directory> getAppDirectory() async => directory;
  @override
  Future<Set<String>> getUsedAppNames() async => {'Code', 'Safari'};
  @override
  Future<Set<String>> getUsedDomains() async => {'github.com'};
}
