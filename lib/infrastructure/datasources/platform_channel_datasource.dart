import 'package:flutter/services.dart';
import '../errors/activity_error_handler.dart';

class PlatformChannelDataSource {
  static const platform = MethodChannel(
    'com.oh-yeah-sea-kit2.activeAppMonitor',
  );

  Future<String> getActiveApp() =>
      withActivityErrors('アクティブなアプリを取得できませんでした。', () async {
        final result = await platform.invokeMethod('getActiveApp');
        return result ?? 'Unknown';
      });

  Future<String> getChromeURL() =>
      withActivityErrors('ChromeのURLを取得できませんでした。', () async {
        final result = await platform.invokeMethod('getChromeURL');
        return result ?? 'Not active';
      });

  Future<double> getLastActivity() =>
      withActivityErrors('最後の操作時刻を取得できませんでした。', () async {
        final result = await platform.invokeMethod('getLastActivity');
        return (result as double?) ?? 0.0;
      });
}
