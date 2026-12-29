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

  /// Finding 97: every write runs through this single queue.
  /// record() is fire-and-forget from the error handlers, and the
  /// rotation is read-modify-write: parallel records used to
  /// overwrite each other's entries, and a repeating build error
  /// did file IO on every frame.
  static Future<void> _writeQueue = Future<void>.value();

  /// Same error (same signature) inside this window is written
  /// once; the repeats are counted, not re-written.
  static const Duration _dedupeWindow = Duration(seconds: 10);
  static String? _lastSignature;
  static DateTime? _lastWrittenAt;
  static int _suppressedRepeats = 0;

  /// Hard rate limit so an error loop cannot turn into an IO
  /// storm even when every error is technically different.
  static const int _maxWritesPerMinute = 30;
  static final List<DateTime> _recentWrites = <DateTime>[];

  static String _signature(Object error, StackTrace? stack) {
    final stackText = stack?.toString() ?? '';
    final head = stackText.length > 500
        ? stackText.substring(0, 500)
        : stackText;
    return '$error\n$head';
  }

  static Future<void> record(Object error, StackTrace? stack) {
    final signature = _signature(error, stack);
    final task = _writeQueue.then((_) => _recordNow(error, stack, signature));
    // The queue itself must survive a failed write.
    _writeQueue = task.then((_) {}, onError: (_) {});
    return task;
  }

  static Future<void> _recordNow(
      Object error, StackTrace? stack, String signature) async {
    try {
      final now = DateTime.now();
      if (signature == _lastSignature &&
          _lastWrittenAt != null &&
          now.difference(_lastWrittenAt!) < _dedupeWindow) {
        _suppressedRepeats++;
        return;
      }
      _recentWrites
          .removeWhere((t) => now.difference(t) >= const Duration(minutes: 1));
      if (_recentWrites.length >= _maxWritesPerMinute) return;
      final f = await _file();
      if (f == null) return;
      var entry = '$now\n$error\n${stack ?? ''}\n';
      if (_suppressedRepeats > 0) {
        entry = '$entry(pichla same error $_suppressedRepeats dafa '
            'repeat hua, dobara nahi likha)\n';
        _suppressedRepeats = 0;
      }
      if (entry.length > 8000) entry = entry.substring(0, 8000);
      // Rotate: keep only the newest half once the cap is hit, so a
      // repeating error cannot grow the file without bound. This
      // read-modify-write is safe now: the queue serializes it
      // against every append (finding 97).
      if (await f.exists() && await f.length() > _maxBytes) {
        final old = await f.readAsString();
        final keep = old.length > _maxBytes ~/ 2
            ? old.substring(old.length - _maxBytes ~/ 2)
            : old;
        await f.writeAsString(keep);
      }
      await f.writeAsString(entry, mode: FileMode.append);
      _lastSignature = signature;
      _lastWrittenAt = now;
      _recentWrites.add(now);
    } catch (_) {}
  }

  static Future<String> read() async {
    try {
      // Let queued writes land first so the log shown in My
      // Profile includes the error that just happened.
      await _writeQueue;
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
