import 'dart:io';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Saves the last crash/error to a file so a close-while-watching can
/// be diagnosed afterwards from My Profile > Last Crash Log.
class CrashLogService {
  static Future<File?> _file() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      return File('${dir.path}/crash_log.txt');
    } catch (_) {
      return null;
    }
  }

  static const int _maxBytes = 64 * 1024;

  static Future<void> record(Object error, StackTrace? stack) async {
    try {
      final f = await _file();
      if (f == null) return;
      var entry = '${DateTime.now()}\n$error\n${stack ?? ''}\n';
      if (entry.length > 8000) entry = entry.substring(0, 8000);
      // Rotate: keep only the newest half once the cap is hit, so a
      // repeating error cannot grow the file without bound.
      if (await f.exists() && await f.length() > _maxBytes) {
        final old = await f.readAsString();
        final keep = old.length > _maxBytes ~/ 2
            ? old.substring(old.length - _maxBytes ~/ 2)
            : old;
        await f.writeAsString(keep);
      }
      await f.writeAsString(entry, mode: FileMode.append);
    } catch (_) {}
  }

  static Future<String> read() async {
    try {
      final f = await _file();
      if (f == null || !await f.exists()) return '';
      final text = await f.readAsString();
      return text.length > 4000
          ? text.substring(text.length - 4000)
          : text;
    } catch (_) {
      return '';
    }
  }

  static void install() {
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      record(details.exception, details.stack);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      record(error, stack);
      return true;
    };
  }
}
