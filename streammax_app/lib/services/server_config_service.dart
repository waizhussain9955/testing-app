import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'server_config.dart';
import 'update_service.dart';

/// Phase 1 of the free GitHub backend plan (Abdul approved 2026-12-28):
/// the server list lives in servers.json at the testing-app repo root,
/// so servers can be enabled/disabled/reordered by editing that file
/// on GitHub — no app update needed.
///
/// Safety rules:
/// - [current] starts as built-in defaults identical to the shipped
///   servers.json, so the app works before any fetch lands.
/// - Fetch is short-timeout and never blocks launch or playback.
/// - Last good config is persisted with a save timestamp and the app
///   version code (finding 57); a cache older than 7 days, saved by
///   another app version, or older than the built-in config version
///   is discarded in favour of defaults, so a dead server disabled
///   in a new build cannot live on forever from an old cache.
/// - A failed/invalid fetch keeps the previous config (or defaults),
///   never an empty server list, and does NOT mark the session
///   loaded: the next [ensureLoaded] retries (throttled to once a
///   minute) instead of needing an app restart.
class ServerConfigService {
  static const String configUrl =
      'https://raw.githubusercontent.com/waizhussain9955/testing-app/main/servers.json';
  static const String _cacheKey = 'streammax_servers_config_v1';
  static const String _cacheAtKey = 'streammax_servers_config_at_v1';
  static const String _cacheAppVersionKey =
      'streammax_servers_config_app_version_v1';
  static const Duration _retryThrottle = Duration(seconds: 60);

  static ServerConfig _current = ServerConfig.defaults;
  static Future<void>? _loading;
  static bool _loadedOnce = false;
  static DateTime? _lastFailedAttemptAt;

  static ServerConfig get current => _current;

  static bool isVisible(String id) => _current.isVisible(id);

  /// Loads cached config, then refreshes from GitHub. Safe to call
  /// repeatedly; concurrent calls share one load. After a successful
  /// fetch, later calls return immediately (config is refreshed once
  /// per app session). After a failed fetch, a later call retries
  /// once the throttle has passed, so network returning mid-session
  /// still picks up the fresh config (finding 57).
  static Future<void> ensureLoaded() {
    if (_loadedOnce) return Future.value();
    final lastFail = _lastFailedAttemptAt;
    if (_loading == null &&
        lastFail != null &&
        DateTime.now().difference(lastFail) < _retryThrottle) {
      return Future.value();
    }
    return _loading ??= _load();
  }

  static Future<void> _load() async {
    var fetchSucceeded = false;
    try {
      // 1. Last good config from disk (instant, offline-safe), but
      // only while it is still usable: fresh enough, saved by this
      // app version, and not older than the built-in defaults.
      try {
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString(_cacheKey);
        if (cached != null && cached.isNotEmpty) {
          final parsed = ServerConfig.tryParse(cached);
          final usable =
              parsed != null &&
              ServerConfig.isCacheUsable(
                cachedVersion: parsed.version,
                savedAtMs: prefs.getInt(_cacheAtKey),
                savedAppVersionCode: prefs.getInt(_cacheAppVersionKey),
                currentAppVersionCode: UpdateService.currentVersionCode,
                nowMs: DateTime.now().millisecondsSinceEpoch,
              );
          if (parsed != null && usable) {
            _current = parsed;
          } else {
            debugPrint(
              '[ServerConfig] cached config stale/old, using defaults',
            );
            await prefs.remove(_cacheKey);
            await prefs.remove(_cacheAtKey);
            await prefs.remove(_cacheAppVersionKey);
          }
        }
      } catch (e) {
        debugPrint('[ServerConfig] cache read error: $e');
      }

      // 2. Fresh config from GitHub, short timeout.
      try {
        final res = await http
            .get(Uri.parse(configUrl))
            .timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          final parsed = ServerConfig.tryParse(res.body);
          if (parsed != null &&
              parsed.version >= ServerConfig.defaults.version &&
              parsed.version >= _current.version) {
            _current = parsed;
            fetchSucceeded = true;
            try {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString(_cacheKey, res.body);
              await prefs.setInt(
                _cacheAtKey,
                DateTime.now().millisecondsSinceEpoch,
              );
              await prefs.setInt(
                _cacheAppVersionKey,
                UpdateService.currentVersionCode,
              );
            } catch (_) {}
            debugPrint(
              '[ServerConfig] loaded v${parsed.version} '
              '(${parsed.servers.length} servers) from GitHub',
            );
          } else {
            // A valid-but-older remote (rollback) is a settled
            // answer, not a failure: keep the newer current config
            // and stop retrying this session. Truly invalid bodies
            // stay retryable.
            if (parsed != null &&
                parsed.version >= ServerConfig.defaults.version) {
              fetchSucceeded = true;
            }
            debugPrint(
              '[ServerConfig] remote config invalid/older, '
              'keeping previous',
            );
          }
        } else {
          debugPrint(
            '[ServerConfig] fetch HTTP ${res.statusCode}, keeping previous',
          );
        }
      } catch (e) {
        debugPrint('[ServerConfig] fetch error, keeping previous: $e');
      }
    } finally {
      // Only a successful fetch ends loading for the session; a
      // failure leaves the door open for a throttled retry.
      if (fetchSucceeded) {
        _loadedOnce = true;
        _lastFailedAttemptAt = null;
      } else {
        _lastFailedAttemptAt = DateTime.now();
      }
      _loading = null;
    }
  }
}
