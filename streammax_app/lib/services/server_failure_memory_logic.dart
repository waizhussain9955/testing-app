import 'dart:convert';

/// Pure logic for per-title server failure memory (no Flutter imports,
/// so tool/server_failure_memory_test.dart can run it standalone).
///
/// A server that definitely fails for one title (not-found page, dummy
/// notice, player error, audio-only stream) is hidden for that title
/// until the entry expires, instead of showing again next open like
/// nothing happened. Other titles are unaffected.
class ServerFailureMemoryLogic {
  static String key({
    required String mediaType,
    required int tmdbId,
    required int season,
    required int episode,
    required String configId,
    // Language mode + server-config version (Finding 41): a
    // failure recorded in Hindi mode must not hide the server in
    // English mode, and a servers.json fix/revive (version bump)
    // must end old per-title bans instead of waiting out 7 days.
    // Empty scope keeps the legacy key for old callers/tests.
    String scope = '',
  }) =>
      scope.isEmpty
          ? '$mediaType|$tmdbId|$season|$episode|$configId'
          : '$mediaType|$tmdbId|$season|$episode|$configId|$scope';

  /// Decode the persisted JSON map of key -> expiry epoch millis,
  /// dropping expired or malformed entries. Never throws.
  static Map<String, int> decode(String? raw, int nowMs) {
    final out = <String, int>{};
    if (raw == null || raw.isEmpty) return out;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return out;
      final maxExpiry = nowMs + 14 * 24 * 60 * 60 * 1000;
      decoded.forEach((k, v) {
        if (k is String && v is num && v.toInt() > nowMs) {
          out[k] = v.toInt() > maxExpiry ? maxExpiry : v.toInt();
        }
      });
      // Finding 208: cap entries, earliest expiry dropped first.
      if (out.length > 500) {
        final sorted = out.entries.toList()
          ..sort((a, b) => a.value.compareTo(b.value));
        for (final e in sorted.take(out.length - 500)) {
          out.remove(e.key);
        }
      }
    } catch (_) {
      return <String, int>{};
    }
    return out;
  }

  static String encode(Map<String, int> entries, int nowMs) {
    final live = <String, int>{};
    entries.forEach((k, v) {
      if (v > nowMs) live[k] = v;
    });
    return jsonEncode(live);
  }

  static bool isFailed(
    Map<String, int> entries, {
    required String mediaType,
    required int tmdbId,
    required int season,
    required int episode,
    required String? configId,
    required int nowMs,
    String scope = '',
  }) {
    if (configId == null || configId.isEmpty) return false;
    final expiry = entries[key(
      mediaType: mediaType,
      tmdbId: tmdbId,
      season: season,
      episode: episode,
      configId: configId,
      scope: scope,
    )];
    return expiry != null && expiry > nowMs;
  }

  static void record(
    Map<String, int> entries, {
    required String mediaType,
    required int tmdbId,
    required int season,
    required int episode,
    required String? configId,
    required int nowMs,
    int days = 7,
    String scope = '',
  }) {
    if (configId == null || configId.isEmpty) return;
    entries[key(
      mediaType: mediaType,
      tmdbId: tmdbId,
      season: season,
      episode: episode,
      configId: configId,
      scope: scope,
    )] = nowMs + (days > 14 ? 14 : days) * 24 * 60 * 60 * 1000;
  }

  static void clear(
    Map<String, int> entries, {
    required String mediaType,
    required int tmdbId,
    required int season,
    required int episode,
    required String? configId,
    String scope = '',
  }) {
    if (configId == null || configId.isEmpty) return;
    entries.remove(key(
      mediaType: mediaType,
      tmdbId: tmdbId,
      season: season,
      episode: episode,
      configId: configId,
      scope: scope,
    ));
  }
}
