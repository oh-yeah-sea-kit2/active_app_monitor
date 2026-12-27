import 'dart:io';

import 'package:flutter/services.dart';

import '../../domain/entities/activity_error.dart';

// Never copy exception messages, file contents, paths or URLs into user-facing
// errors. Native exceptions may contain all of these.
ActivityError activityError(Object error, String message) {
  if (error is ActivityError) return error;
  if (error is FileSystemException) {
    final code = error.osError?.errorCode;
    if (code == 1 || code == 13) {
      return ActivityError(
        message: message,
        type: ErrorType.permissionDenied,
        suggestion: '保存先フォルダの読み書き権限と、システム設定の「プライバシーとセキュリティ」を確認してから再試行してください。',
      );
    }
    if (code == 28) {
      return ActivityError(
        message: message,
        type: ErrorType.diskFull,
        suggestion: 'ディスクの空き容量を増やしてから再試行してください。',
      );
    }
    return ActivityError(
      message: message,
      type: ErrorType.fileAccess,
      suggestion: '保存先フォルダが利用できることと、読み書き権限を確認してから再試行してください。',
    );
  }
  if (error is FormatException || error is TypeError) {
    return ActivityError(
      message: message,
      type: ErrorType.dataCorruption,
      suggestion: '書類フォルダの「active_app_monitor」にある設定ファイル「settings.json」、または「activities」内の記録ファイルのJSON形式を確認し、バックアップから復元してから再試行してください。原本は削除しないでください。',
    );
  }
  if (error is PlatformException &&
      const {
        'chrome_permission_denied',
        '-1743',
      }.contains(error.code.toLowerCase())) {
    return ActivityError(
      message: message,
      type: ErrorType.permissionDenied,
      suggestion:
          'システム設定の「プライバシーとセキュリティ」→「オートメーション」で、このアプリによるGoogle Chromeの操作を許可してから再試行してください。',
    );
  }
  if (error is PlatformException &&
      error.code.toLowerCase() == 'permission_denied') {
    return ActivityError(
      message: message,
      type: ErrorType.permissionDenied,
      suggestion: 'システム設定の「プライバシーとセキュリティ」で、このアプリに必要な権限を確認してから再試行してください。',
    );
  }
  if (error is SocketException) {
    return ActivityError(
      message: message,
      type: ErrorType.networkError,
      suggestion: 'ネットワーク接続を確認してから再試行してください。',
    );
  }
  return ActivityError(
    message: message,
    type: ErrorType.unknown,
    suggestion: 'アプリを再起動してください。問題が続く場合はエラーの種類を添えてお問い合わせください。',
  );
}

Future<T> withActivityErrors<T>(
  String message,
  Future<T> Function() operation,
) async {
  try {
    return await operation();
  } on FileSystemException catch (error, stack) {
    Error.throwWithStackTrace(activityError(error, message), stack);
  } on SocketException catch (error, stack) {
    Error.throwWithStackTrace(activityError(error, message), stack);
  } on FormatException catch (error, stack) {
    Error.throwWithStackTrace(activityError(error, message), stack);
  } on PlatformException catch (error, stack) {
    Error.throwWithStackTrace(activityError(error, message), stack);
  } on MissingPluginException catch (error, stack) {
    Error.throwWithStackTrace(activityError(error, message), stack);
  }
}

// A valid JSON document can still have an invalid entity shape or field type.
T decodeActivityData<T>(T Function() decode, String message) {
  try {
    return decode();
  } on TypeError catch (error, stack) {
    Error.throwWithStackTrace(activityError(error, message), stack);
  }
}
