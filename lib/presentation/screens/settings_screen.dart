import 'dart:io';
import 'package:path/path.dart' as path;
import 'package:flutter/material.dart';
import '../../domain/entities/monitor_settings.dart';
import '../../domain/repositories/settings_repository.dart';
import '../widgets/settings/app_settings_dialog.dart';
import '../widgets/settings/add_domain_dialog.dart';
import '../widgets/settings/settings_header.dart';
import '../widgets/settings/monitor_app_list_item.dart';
import '../widgets/settings/settings_file_paths.dart';
import '../../domain/entities/activity_error.dart';
import '../../infrastructure/errors/activity_error_handler.dart';
import '../widgets/activity_error_view.dart';

class SettingsScreen extends StatefulWidget {
  final SettingsRepository settingsRepository;

  const SettingsScreen({Key? key, required this.settingsRepository})
      : super(key: key);

  @override
  _SettingsScreenState createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  MonitorSettings? _settings;
  final _domainController = TextEditingController();
  String? _appDirectoryPath;
  String? _activitiesDirectoryPath;
  ActivityError? _error;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    try {
      final settings = await widget.settingsRepository.getSettings();
      await _loadDirectoryPaths();
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _error = null;
      });
    } on ActivityError catch (error, stack) {
      ErrorNotificationService.logError(error, stack);
      if (!mounted) return;
      setState(() => _error = error);
    }
  }

  Future<void> _loadDirectoryPaths() async {
    final directory = await widget.settingsRepository.getAppDirectory();
    final activitiesDir = Directory(path.join(directory.path, 'activities'));
    await withActivityErrors('アクティビティの保存先を開けませんでした。', () async {
      if (!await activitiesDir.exists()) {
        await activitiesDir.create(recursive: true);
      }
    });

    if (!mounted) return;
    setState(() {
      _appDirectoryPath = directory.path;
      _activitiesDirectoryPath = activitiesDir.path;
    });
  }

  void _showAppSettingsDialog(AppMonitorSetting? app) {
    showDialog(
      context: context,
      builder: (context) => AppSettingsDialog(
        app: app,
        settingsRepository: widget.settingsRepository,
        settings: _settings!,
        onSettingsChanged: _loadSettings,
      ),
    );
  }

  void _showAddDomainDialog() {
    showDialog(
      context: context,
      builder: (context) => AddDomainDialog(
        domainController: _domainController,
        settingsRepository: widget.settingsRepository,
        settings: _settings!,
        onSettingsChanged: _loadSettings,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_settings == null || _error != null) {
      return Scaffold(
        appBar: AppBar(
          title: Text('監視設定'),
          backgroundColor: Colors.blue.shade100,
        ),
        body: _error != null
            ? ActivityErrorView(error: _error!, onRetry: _loadSettings)
            : Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('監視設定'),
        backgroundColor: Colors.blue.shade100,
        elevation: 0,
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAppSettingsDialog(null),
        child: Icon(Icons.add),
        tooltip: '監視アプリを追加',
        backgroundColor: Colors.blue.shade400,
      ),
      body: Column(
        children: [
          SettingsHeader(),
          Expanded(
            child: ListView(
              padding: EdgeInsets.all(16),
              children: [
                ..._settings!.targetApps.map(
                  (app) => MonitorAppListItem(
                    app: app,
                    settings: _settings!,
                    settingsRepository: widget.settingsRepository,
                    onSettingsChanged: _loadSettings,
                    onShowAppSettings: _showAppSettingsDialog,
                    onShowAddDomain: _showAddDomainDialog,
                  ),
                ),
                if (_appDirectoryPath != null &&
                    _activitiesDirectoryPath != null)
                  SettingsFilePaths(
                    appDirectoryPath: _appDirectoryPath!,
                    activitiesDirectoryPath: _activitiesDirectoryPath!,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _domainController.dispose();
    super.dispose();
  }
}
