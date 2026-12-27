import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../domain/entities/activity_error.dart';
import '../../infrastructure/datasources/platform_channel_datasource.dart';

class ErrorNotificationService {
  static void logError(ActivityError error, [StackTrace? stack]) {
    // Production logs contain only the category. Even debug logs exclude the
    // original exception, whose text can contain private activity data.
    if (kDebugMode) {
      developer.log(
        'ActivityError: ${error.type.name}',
        name: 'active_app_monitor',
        level: 1000,
        stackTrace: stack,
      );
    } else {
      unawaited(PlatformChannelDataSource.platform.invokeMethod<void>(
        'logActivityError',
        error.type.name,
      ));
    }
  }

  static Future<void> run(
    BuildContext context,
    Future<void> Function() operation,
  ) async {
    while (context.mounted) {
      try {
        await operation();
        return;
      } on ActivityError catch (error, stack) {
        logError(error, stack);
        if (!context.mounted) return;
        final retry = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('エラーが発生しました'),
            content: SingleChildScrollView(child: _ErrorDescription(error)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('閉じる'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('再試行'),
              ),
            ],
          ),
        );
        if (retry != true) return;
      }
    }
  }
}

class ActivityErrorView extends StatelessWidget {
  final ActivityError error;
  final VoidCallback onRetry;

  const ActivityErrorView({
    super.key,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ErrorDescription(error),
                const SizedBox(height: 16),
                ElevatedButton(onPressed: onRetry, child: const Text('再試行')),
              ],
            ),
          ),
        ),
      );
}

class _ErrorDescription extends StatelessWidget {
  final ActivityError error;
  const _ErrorDescription(this.error);

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(error.message, style: const TextStyle(fontSize: 18)),
          if (error.detail != null) Text(error.detail!),
          if (error.suggestion != null) ...[
            const SizedBox(height: 12),
            Text('対処法: ${error.suggestion}',
                style: const TextStyle(fontSize: 16)),
          ],
          const SizedBox(height: 8),
          Text('エラーの種類: ${error.type.name}'),
        ],
      );
}
