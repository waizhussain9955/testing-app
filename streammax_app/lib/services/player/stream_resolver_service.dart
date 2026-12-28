import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../models/movie.dart';
import '../api_service.dart';
import '../server_config_service.dart';
import '../server_failure_memory.dart';
import '../moviebox_service.dart';
import '../netmirror_service.dart';
import '../../providers/hdhub4u_provider.dart';
import 'title_identity_logic.dart';

enum StreamMediaKind { hls, mp4, embed, invalid }

/// Resolves authorized streaming servers for Movies & TV Episodes,
/// validates URLs, and distinguishes HLS, MP4, and WebView embed playback.
class StreamResolverService {
  /// Determines playback type safely using [Uri.tryParse].
  static StreamMediaKind detectMediaKind(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return StreamMediaKind.invalid;

    final baseUrl = trimmed.split('#').first;
    final uri = Uri.tryParse(baseUrl);
    if (uri == null) return StreamMediaKind.invalid;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return StreamMediaKind.invalid;
    if (uri.host.isEmpty) return StreamMediaKind.invalid;

    final pathLower = uri.path.toLowerCase();
    final fullLower = baseUrl.toLowerCase();
    if (pathLower.endsWith('.m3u8') || fullLower.contains('.m3u8')) {
      return StreamMediaKind.hls;
    }
    if (pathLower.endsWith('.mp4') ||
        pathLower.endsWith('.mkv') ||
        fullLower.contains('.mp4')) {
      return StreamMediaKind.mp4;
    }
    return StreamMediaKind.embed;
  }

  /// Resolves available servers for [movie] in parallel with bounded timeouts
  /// so launching the player is fast and resilient.
  static Future<({
    List<StreamServer> servers,
    String? movieBoxUrl,
    String? netMirrorUrl,
  })> resolveServers(
    Movie movie, {
    bool isTv = false,
    int season = 1,
    int episode = 1,
    required bool isHindiAudio,
  }) async {
    String? movieBoxUrl;
    String? netMirrorUrl;
    String? hdHubWatchUrl;

    // Server config (servers.json on GitHub) refreshes in parallel;
    // built-in defaults apply until it lands, so this never blocks
    // or empties the server list. Short bound only.
    await ServerConfigService.ensureLoaded()
        .timeout(const Duration(seconds: 2), onTimeout: () {})
        .catchError((_) {});
    final config = ServerConfigService.current;

    // HD Hindi (Play4u) availability runs in parallel with the Hindi
    // providers below (3s bounded, session-cached), so the server list
    // is not slowed and HD Hindi only shows when the title is there.
    final hdHindiFuture = !config.isVisible('play4u')
        ? Future<bool>.value(false)
        : ApiService.checkHdHindiAvailable(
      imdbId: movie.imdbId,
      tmdbId: movie.id,
      isTv: isTv,
      season: season,
      episode: episode,
    );

    final shouldCheckHindiProviders =
        isHindiAudio || movie.prefersHindiDubByDefault;

    if (shouldCheckHindiProviders) {
      final results = await Future.wait<String?>([
        !config.isVisible('moviebox')
            ? Future<String?>.value(null)
            : MovieBoxService.getHindiStream(
          tmdbId: movie.id,
          isTv: isTv,
          season: season,
          episode: episode,
          title: movie.title,
          year: movie.year,
          expectedRuntimeMinutes: movie.runtime ?? (isTv ? 20 : 40),
        ).timeout(const Duration(seconds: 4), onTimeout: () => null).catchError((_) => null),
        !config.isVisible('netmirror')
            ? Future<String?>.value(null)
            : NetMirrorService.resolveStream(
          movie.title,
          isTv: isTv,
          season: season,
          episode: episode,
          tmdbId: movie.id,
        ).timeout(const Duration(seconds: 4), onTimeout: () => null).catchError((_) => null),
        // HDHub4u Watch Online, availability-gated: only a resolved
        // watch player URL adds the server. Sitemap cache is warmed
        // on Home, so this is normally fast; 6s bound on a cold cache.
        !config.isVisible('hdhub4u')
            ? Future<String?>.value(null)
            : HdHub4uProvider()
                .resolveWatchUrl(
              title: movie.title,
              year: movie.year,
              isTv: isTv,
              season: season,
              episode: episode,
            )
            .timeout(const Duration(seconds: 6), onTimeout: () => null)
            .catchError((_) => null),
      ]);
      movieBoxUrl = results[0];
      netMirrorUrl = results[1];
      hdHubWatchUrl = results[2];
    } else {
      // Even for English movies, try fast MovieBox direct MP4 resolution (~1-1.5s)
      // so playback starts instantly without ad-heavy third-party iframe delays.
      final match = !config.isVisible('moviebox')
          ? null
          : await MovieBoxService.resolveDownloadStream(
        title: movie.title,
        year: movie.year,
        tmdbId: movie.id > 0 ? movie.id : null,
        isTv: isTv,
        season: season,
        episode: episode,
        preferHindi: false,
        expectedRuntimeMinutes: movie.runtime ?? (isTv ? 20 : 40),
      ).timeout(const Duration(seconds: 4), onTimeout: () => null).catchError((_) => null);
      movieBoxUrl = match?.streamUrl;
    }

    final hdHindiAvailable = await hdHindiFuture;

    final rawServers = ApiService.generateServers(
      movie.id,
      isTv: isTv,
      season: season,
      episode: episode,
      isHindiAudio: isHindiAudio,
      netMirrorStreamUrl: netMirrorUrl,
      movieBoxStreamUrl: movieBoxUrl,
      hdHubWatchUrl: hdHubWatchUrl,
      originalLanguage: movie.originalLanguage,
      imdbId: movie.imdbId,
      hdHindiAvailable: hdHindiAvailable,
    );

    // Filter out any malformed/invalid URLs before handing to PlayerScreen
    final validServers = rawServers
        .where((s) => detectMediaKind(s.url) != StreamMediaKind.invalid)
        .toList();

    // Server-list honesty: hide servers that already failed for this
    // title, and embed servers whose page definitely says not-found.
    final honestServers = await filterServersForTitle(
      movie: movie,
      servers: validServers,
      isTv: isTv,
      season: season,
      episode: episode,
    );

    return (
      servers: validServers,
      movieBoxUrl: movieBoxUrl,
      netMirrorUrl: netMirrorUrl,
    );
  }

  /// Hide servers that should not be offered for this title:
  /// - servers remembered as failed for this exact title/episode
  ///   (see [ServerFailureMemory], 7-day expiry),
  /// - embed servers whose page definitely answers not-found
  ///   (HTTP 404/410 or a visible not-found message), and
  /// - embed servers whose page clearly names a different title
  ///   (wrong movie; see [TitleIdentityLogic]).
  ///
  /// Embed probes run in parallel with a short bound and fail OPEN:
  /// a timeout, 403/429/5xx or any inconclusive answer keeps the
  /// server listed, because region/bot blocks must not hide a server
  /// that works from the user's phone. Provider/direct servers
  /// (MovieBox, NetMirror, HDHub4u, Play4u) are already
  /// availability-gated and are not probed here.
  ///
  /// The list is renumbered after filtering. It is never emptied:
  /// if everything would be hidden, the first server stays so the
  /// user is never trapped with no way to try.
  static Future<List<StreamServer>> filterServersForTitle({
    required Movie movie,
    required List<StreamServer> servers,
    bool isTv = false,
    int season = 1,
    int episode = 1,
    bool probeEmbeds = true,
  }) async {
    if (servers.isEmpty) return servers;
    await ServerFailureMemory.ensureLoaded()
        .timeout(const Duration(seconds: 1), onTimeout: () {})
        .catchError((_) {});
    final mediaType = isTv ? 'tv' : 'movie';
    var kept = servers
        .where((s) => !ServerFailureMemory.isFailed(
              mediaType: mediaType,
              tmdbId: movie.id,
              season: season,
              episode: episode,
              configId: s.configId,
            ))
        .toList();

    if (probeEmbeds && kept.length > 1) {
      final config = ServerConfigService.current;
      final embedServers = kept.where((s) {
        final entry = s.configId == null ? null : config.byId(s.configId!);
        return entry != null && entry.isEmbed && entry.id != 'play4u';
      }).toList();
      if (embedServers.isNotEmpty) {
        final results = await Future.wait<bool>(
          embedServers.map((s) => _embedProbeReject(s.url, movie.title)),
        ).timeout(
          const Duration(seconds: 3),
          onTimeout: () => List<bool>.filled(embedServers.length, false),
        ).catchError(
          (_) => List<bool>.filled(embedServers.length, false),
        );
        final deadIds = <String>{};
        for (var i = 0; i < embedServers.length; i++) {
          if (results[i] && embedServers[i].configId != null) {
            deadIds.add(embedServers[i].configId!);
            ServerFailureMemory.recordFailure(
              mediaType: mediaType,
              tmdbId: movie.id,
              season: season,
              episode: episode,
              configId: embedServers[i].configId,
            );
          }
        }
        if (deadIds.isNotEmpty) {
          kept = kept.where((s) => !deadIds.contains(s.configId)).toList();
        }
      }
    }

    if (kept.isEmpty) kept = [servers.first];
    return _renumber(kept);
  }

  static List<StreamServer> _renumber(List<StreamServer> servers) {
    final labelRe = RegExp(r'^Server \d+ \((.*)\)$');
    return [
      for (var i = 0; i < servers.length; i++)
        StreamServer(
          id: i + 1,
          name:
              'Server ${i + 1} (${labelRe.firstMatch(servers[i].name)?.group(1) ?? servers[i].name})',
          quality: servers[i].quality,
          url: servers[i].url,
          backupUrl: servers[i].backupUrl,
          status: servers[i].status,
          configId: servers[i].configId,
        ),
    ];
  }

  /// True only on a definite rejection: a not-found answer, or a
  /// page that clearly names a different title than [expectedTitle]
  /// (wrong movie). Visible text only for not-found markers:
  /// script/style payloads are stripped first, because some players
  /// (Nxsha) carry a hidden "PAGE NOT FOUND" boundary in their JS
  /// bundle even when the player page itself is fine. Title
  /// identity uses <title>/og:title/<h1> candidates and fails open
  /// on inconclusive pages (JS shell, brand only, region block).
  static Future<bool> _embedProbeReject(
      String rawUrl, String expectedTitle) async {
    try {
      final res = await http.get(
        Uri.parse(rawUrl.split('#').first),
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36',
        },
      ).timeout(const Duration(milliseconds: 2500));
      if (res.statusCode == 404 || res.statusCode == 410) return true;
      if (res.statusCode != 200) return false;
      final candidates = TitleIdentityLogic.extractCandidates(res.body);
      if (TitleIdentityLogic.verdictForCandidates(
              expectedTitle, candidates) ==
          TitleVerdict.mismatch) {
        return true;
      }
      var body = res.body.toLowerCase();
      body = body.replaceAll(
          RegExp(r'<script[\s\S]*?</script>'), ' ');
      body = body.replaceAll(RegExp(r'<style[\s\S]*?</style>'), ' ');
      body = body.replaceAll(RegExp(r'<[^>]+>'), ' ');
      const markers = [
        'media not found',
        'video not found',
        'content not found',
        "we couldn't find this content",
        'episode is not available',
        'cannot get /',
      ];
      return markers.any(body.contains);
    } catch (_) {
      return false;
    }
  }

  /// Performs a fast HEAD/GET reachability check for a server URL.
  static Future<bool> probeServerReachable(String rawUrl) async {
    final kind = detectMediaKind(rawUrl);
    if (kind == StreamMediaKind.invalid) return false;
    final cleanUrl = rawUrl.split('#').first;
    try {
      final res = await http
          .get(
            Uri.parse(cleanUrl),
            headers: const {
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36',
            },
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode < 200 || res.statusCode >= 400) return false;
      final bodyLower = res.body.toLowerCase();
      if (bodyLower.contains('media not found') ||
          bodyLower.contains("we couldn't find this content") ||
          bodyLower.contains('captcha-button')) {
        return false;
      }
      return true;
    } catch (e) {
      debugPrint('[StreamResolver] Probe failed for $cleanUrl: $e');
      return false;
    }
  }
}
