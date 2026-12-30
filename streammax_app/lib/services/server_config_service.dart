import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'server_config.dart';
import 'update_service.dart';

/// Free backend config loader (Phase 1 GitHub, Phase 3 hardened):
/// the server list lives in servers.json at the testing-app repo
/// root, so servers can be enabled/disabled/reordered by editing
/// that file on GitHub — no app update needed.
///
/// Source chain, first good answer wins:
/// 1. Cloudflare Workers `/config`, only when `backend.workersUrl`
///    is set in the last known config (empty = not deployed yet,
///    skipped entirely, app runs GitHub-only exactly as before).
/// 2. GitHub raw servers.json (conditional request with ETag, so
///    an unchanged file costs a tiny 304 instead of a full body).
/// 3. Mirror config URL (jsDelivr copy of the same GitHub file),
///    so GitHub raw being down/blocked cannot freeze the list.
/// 4. Last good config cached on disk (7 days, same app version).
/// 5. Built-in defaults identical to the shipped servers.json.
///
/// Safety rules:
/// - [current] starts as built-in defaults, so the app works
///   before any fetch lands and fully offline.
/// - Fetch is short-timeout and never blocks launch or playback.
/// - A stale/invalid answer from one source never replaces a
///   newer config; the next source is tried instead. A failed
///   round keeps the previous config and retries next call
///   (throttled), instead of needing an app restart.
class ServerConfigService {
  static const String configUrl =
      'https://raw.githubusercontent.com/waizhussain9955/testing-app/main/servers.json';
  static const String _cacheKey = 'streammax_servers_config_v1';
  static const String _cacheAtKey = 'streammax_servers_config_at_v1';
  static const String _cacheAppVersionKey =
      'streammax_servers_config_app_version_v1';
  static const String _etagKey = 'streammax_servers_config_etag_v1';
  static const String _etagUrlKey = 'streammax_servers_config_etag_url_v1';
  static const Duration _retryThrottle = Duration(seconds: 60);

  static ServerConfig _current = ServerConfig.defaults;
  static Future<void>? _loading;
  static bool _loadedOnce = false;
  static DateTime? _lastFailedAttemptAt;

  static ServerConfig get current => _current;

  /// Finding 226: true once a config round has settled (fresh,
  /// cached, or all sources failed and defaults stand). Ads must
  /// wait for this before first load, otherwise built-in defaults
  /// (ads ON) win the race against a backend ads-OFF switch.
  static final ValueNotifier<bool> settled = ValueNotifier<bool>(false);

  /// Finding 238: bumps whenever [current] is replaced (cache or
  /// fresh fetch), so ads/UI listening here react to a backend
  /// switch in the same session instead of only on next launch.
  static final ValueNotifier<int> configRevision = ValueNotifier<int>(0);
  static String? _currentBodyHash;

  static void _setCurrent(ServerConfig config, String body) {
    final hash = _hash(body);
    if (identical(_current, config) && _currentBodyHash == hash) return;
    _current = config;
    _currentBodyHash = hash;
    configRevision.value++;
  }

  static String _hash(String body) {
    var h = 0x811c9dc5;
    for (final c in body.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16);
  }

  static bool isVisible(String id) => _current.isVisible(id);

  /// Ordered config sources for this round. Workers first only
  /// when a URL is known from cache/defaults/config; mirror last.
  /// Pure-ish (reads [current]) so the chain is easy to reason
  /// about: no Workers URL = [GitHub raw, mirror], the old
  /// behaviour plus one free fallback.
  static List<String> sourceUrls() {
    final urls = <String>[];
    final workers = _current.backend.workersUrl;
    if (workers.isNotEmpty) urls.add('$workers/config');
    urls.add(configUrl);
    final mirror = _current.backend.mirrorConfigUrl;
    if (mirror.isNotEmpty && !urls.contains(mirror)) urls.add(mirror);
    return urls;
  }

  /// Loads cached config, then refreshes from the source chain.
  /// Safe to call repeatedly; concurrent calls share one load.
  /// After a successful fetch, later calls return immediately
  /// (config is refreshed once per app session). After a failed
  /// round, a later call retries once the throttle has passed, so
  /// network returning mid-session still picks up fresh config.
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

  /// Finding 238: how long ads may wait for the config round to
  /// settle. The source chain is sequential and each source gets
  /// an 8s fetch timeout (GitHub raw, then the mirror = up to
  /// 16s; +Workers = 24s), so a flat 10s ads wait expired
  /// mid-chain and preloaded with built-in defaults (ads ON)
  /// before a backend ads-OFF in the mirror could land. Wait
  /// for the whole chain, plus slack for the cache read.
  static Duration get settledWaitTimeout =>
      Duration(seconds: sourceUrls().length * 8 + 2);

  /// Waits until the current config round settles (or the whole
  /// source chain has had its chance), whichever comes first.
  /// Never throws: on timeout the caller proceeds with whatever
  /// config stands, and the configRevision listener still
  /// applies a late backend switch in-session.
  static Future<void> waitForSettled() async {
    if (settled.value) return;
    try {
      await ensureLoaded().timeout(settledWaitTimeout);
    } catch (_) {}
  }

  static Future<void> _load() async {
    var fetchSucceeded = false;
    try {
      // 1. Last good config from disk (instant, offline-safe), but
      // only while it is still usable: fresh enough, saved by this
      // app version, and not older than the built-in defaults.
      // This also restores a known Workers URL for step 2.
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
            _setCurrent(parsed, cached);
          } else {
            debugPrint(
              '[ServerConfig] cached config stale/old, using defaults',
            );
            await prefs.remove(_cacheKey);
            await prefs.remove(_cacheAtKey);
            await prefs.remove(_cacheAppVersionKey);
            await prefs.remove(_etagKey);
            await prefs.remove(_etagUrlKey);
          }
        }
      } catch (e) {
        debugPrint('[ServerConfig] cache read error: $e');
      }

      // 2. Fresh config from the source chain, short timeout each.
      final urls = sourceUrls();
      for (var i = 0; i < urls.length; i++) {
        final outcome = await _fetchFrom(urls[i], sourceIndex: i);
        if (outcome == _FetchOutcome.accepted ||
            outcome == _FetchOutcome.notModified) {
          fetchSucceeded = true;
          break;
        }
        if (outcome == _FetchOutcome.settledOlder) {
          // A valid config exists but is older than what we hold
          // (e.g. mirror lagging behind GitHub). Keep trying the
          // next source for a newer one, but remember this round
          // got a real answer so we do not retry all session.
          fetchSucceeded = true;
        }
        // failed / settledOlder: fall through to the next source.
      }
    } finally {
      // Only a settled round ends loading for the session; total
      // failure leaves the door open for a throttled retry.
      if (fetchSucceeded) {
        _loadedOnce = true;
        _lastFailedAttemptAt = null;
      } else {
        _lastFailedAttemptAt = DateTime.now();
      }
      _loading = null;
      settled.value = true;
    }
  }

  static Future<_FetchOutcome> _fetchFrom(String url,
      {required int sourceIndex}) async {
    try {
      final headers = <String, String>{};
      // Conditional request: only reuse an ETag for the exact URL
      // it came from (GitHub raw and the mirror have different
      // ETags for the same file).
      try {
        final prefs = await SharedPreferences.getInstance();
        final etag = prefs.getString(_etagKey);
        if (etag != null &&
            etag.isNotEmpty &&
            prefs.getString(_etagUrlKey) == url) {
          headers['If-None-Match'] = etag;
        }
      } catch (_) {}
      final res = await http
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 8)); // slow mobile data: 32KB config
      if (res.statusCode == 304) {
        debugPrint('[ServerConfig] $url unchanged (304), keeping cache');
        return _FetchOutcome.notModified;
      }
      if (res.statusCode != 200) {
        debugPrint('[ServerConfig] $url HTTP ${res.statusCode}');
        return _FetchOutcome.failed;
      }
      final parsed = ServerConfig.tryParse(res.body);
      if (parsed == null || parsed.version < ServerConfig.defaults.version) {
        debugPrint('[ServerConfig] $url invalid/old, trying next source');
        return _FetchOutcome.failed;
      }
      if (parsed.version < _current.version) {
        debugPrint(
          '[ServerConfig] $url v${parsed.version} older than '
          'current v${_current.version}, trying next source',
        );
        return _FetchOutcome.settledOlder;
      }
      // Finding 227: a lagging mirror (any non-canonical source)
      // must not overwrite a same-version config we already hold
      // with different content; only the canonical first source
      // may replace same-version content (ads switch edits).
      if (sourceIndex > 0 &&
          parsed.version == _current.version &&
          _currentBodyHash != null &&
          _hash(res.body) != _currentBodyHash) {
        debugPrint('[ServerConfig] $url same-version mirror '
            'differs, keeping current');
        return _FetchOutcome.settledOlder;
      }
      _setCurrent(parsed, res.body);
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
        final etag = res.headers['etag'];
        if (etag != null && etag.isNotEmpty) {
          await prefs.setString(_etagKey, etag);
          await prefs.setString(_etagUrlKey, url);
        } else {
          await prefs.remove(_etagKey);
          await prefs.remove(_etagUrlKey);
        }
      } catch (_) {}
      debugPrint(
        '[ServerConfig] loaded v${parsed.version} '
        '(${parsed.servers.length} servers) from $url',
      );
      return _FetchOutcome.accepted;
    } catch (e) {
      debugPrint('[ServerConfig] fetch error $url: $e');
      return _FetchOutcome.failed;
    }
  }
}

enum _FetchOutcome { accepted, notModified, settledOlder, failed }
