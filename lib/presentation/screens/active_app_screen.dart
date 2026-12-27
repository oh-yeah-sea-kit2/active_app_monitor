import 'package:flutter/material.dart';
import 'dart:async';
import '../../application/services/activity_service.dart';
import '../../domain/entities/app_activity.dart';
import '../widgets/activity_display.dart';
import '../screens/settings_screen.dart';
import '../screens/work_duration_report_screen.dart';
import '../../domain/entities/activity_error.dart';
import '../widgets/activity_error_view.dart';

class ActiveAppScreen extends StatefulWidget {
  final ActivityService activityService;

  const ActiveAppScreen({Key? key, required this.activityService})
      : super(key: key);

  @override
  _ActiveAppScreenState createState() => _ActiveAppScreenState();
}

class _ActiveAppScreenState extends State<ActiveAppScreen> {
  AppActivity? _currentActivity;
  Timer? _timer;
  ActivityError? _error;
  bool _isPolling = false;

  @override
  void initState() {
    super.initState();
    _startMonitoring();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startMonitoring() {
    // 2秒ごとにアクティビティを取得
    _timer = Timer.periodic(const Duration(seconds: 2), (timer) async {
      await _poll();
    });
  }

  Future<void> _poll() async {
    if (_isPolling) return;
    _isPolling = true;
    try {
      final activity = await widget.activityService.getCurrentActivity();
      if (activity.chromeUrlError != null) {
        ErrorNotificationService.logError(activity.chromeUrlError!);
      }
      if (!mounted) return;
      setState(() {
        _currentActivity = activity;
        _error = null;
      });
    } on ActivityError catch (error, stack) {
      ErrorNotificationService.logError(error, stack);
      if (!mounted) return;
      setState(() => _error = error);
    } finally {
      _isPolling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Active App Monitor'),
        actions: [
          IconButton(
            icon: Icon(Icons.bar_chart),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => WorkDurationReportScreen(
                    activityService: widget.activityService,
                  ),
                ),
              );
            },
          ),
          IconButton(
            icon: Icon(Icons.settings),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => SettingsScreen(
                    settingsRepository:
                        widget.activityService.settingsRepository,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: Center(
        child: _error != null
            ? Column(children: [
                const Padding(
                  padding: EdgeInsets.only(top: 24),
                  child: Text('情報を取得できませんでした。次の更新時に再試行します。'),
                ),
                Expanded(child: ActivityErrorView(error: _error!, onRetry: _poll)),
              ])
            : _currentActivity == null
                ? CircularProgressIndicator()
                : _currentActivity!.chromeUrlError != null
                    ? Column(children: [
                        Expanded(
                          child: ActivityErrorView(
                            error: _currentActivity!.chromeUrlError!,
                            onRetry: _poll,
                          ),
                        ),
                        Expanded(
                          child: ActivityDisplay(activity: _currentActivity!),
                        ),
                      ])
                    : ActivityDisplay(activity: _currentActivity!),
      ),
    );
  }
}
