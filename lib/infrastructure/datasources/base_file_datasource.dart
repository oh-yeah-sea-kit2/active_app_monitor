import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import '../errors/activity_error_handler.dart';

abstract class BaseFileDataSource {
  static const String appDirName = 'active_app_monitor';

  Future<String> get _basePath async {
    final directory = await getApplicationDocumentsDirectory();
    return path.join(directory.path, appDirName);
  }

  Future<Directory> get appDir =>
      withActivityErrors('保存先フォルダを開けませんでした。', () async {
        final base = await _basePath;
        final dir = Directory(base);
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        return dir;
      });
}
