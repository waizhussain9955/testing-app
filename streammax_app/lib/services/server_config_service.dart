import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'server_config.dart';

/// Phase 1 of the free GitHub backend plan (Abdul approved 2026-12-28):
/// the server list lives in servers.json at the testing-app repo root,
/// so servers can be enabled/disabled/reordered by editing that file
/// on GitHub — no app update needed.
///
/// Safety rules:
/// - [current] starts as built-in defaults identical to the shipped
///   servers.json, so the app works before any fetch lands.
/// - Fetch is short-timeout and never blocks launch or playback.
/// - Last good config is persisted; a failed/invalid fetch keeps the
///   previous config (or defaults), never an empty server list.
class ServerConfigService {
  static const String configUrl =
      'https://raw.githubusercontent.com/waizhussain9955/testing-app/main/servers.json';
  static const String _cacheKey = 'streammax_servers_config_v1';

  static ServerConfig _current = ServerConfig.defaults;
  static Future<void>? _loading;
  static bool _loadedOnce = false;

  static ServerConfig get current => _current;

  static bool isVisible(String id) => _current.isVisible(id);

  /// Loads cached config, then refreshes from GitHub. Safe to call
  /// repeatedly; concurrent calls share one load. After the first
  /// successful pass, later calls return immediately (config is
  /// refreshed once per app session, which is enough for Phase 1).
  static Future<void> ensureLoaded() {
    if (_loadedOnce) return Future.value();
    return _loading ??= _load();
  }

  static Future<void> _load() async {
    try {
      // 1. Last good config from disk (instant, offline-safe).
      try {
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString(_cacheKey);
        if (cached != null && cached.isNotEmpty) {
          final parsed = ServerConfig.tryParse(cached);
          if (parsed != null) _current = parsed;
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
          if (parsed != null) {
            _current = parsed;
            try {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString(_cacheKey, res.body);
            } catch (_) {}
            debugPrint(
              '[ServerConfig] loaded v${parsed.version} '
              '(${parsed.servers.length} servers) from GitHub',
            );
          } else {
            debugPrint(
              '[ServerConfig] remote config invalid, keeping previous',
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
      _loadedOnce = true;
      _loading = null;
    }
  }
}
