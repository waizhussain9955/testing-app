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

    // Finding 78: media kind comes from the URL PATH suffix only.
    // A ".mp4"/".m3u8" substring in the query (e.g. an embed page
    // carrying ?file=movie.mp4 or a redirect token) must not turn
    // an embed page into a direct-media player, and a direct file
    // is recognised by its real extension (.m3u8/.mp4/.mkv at the
    // end of the path, query string ignored).
    final pathLower = uri.path.toLowerCase();
    if (pathLower.endsWith('.m3u8')) {
      return StreamMediaKind.hls;
    }
    if (pathLower.endsWith('.mp4') || pathLower.endsWith('.mkv')) {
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
          year: movie.year,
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
      isHindiAudio: isHindiAudio,
    );

    return (
      servers: honestServers,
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
  ///   (wrong movie; see [TitleIdentityLogic]), and
  /// - embed servers whose page refuses this browser outright
  ///   ("open in Chrome" / "unsupported browser" style messages).
  ///
  /// Ranking is three-state: servers confirmed OK for this title
  /// (availability-gated providers, plus embeds whose page names
  /// the right title) rank first in config order; inconclusive
  /// embeds (JS shell, region/bot answer, timeout) keep their
  /// config order behind them, so they fall below the visible
  /// top-5 cap instead of taking a visible slot on no evidence.
  ///
  /// Embed probes run in parallel with a short bound and fail OPEN:
  /// a timeout, 403/429/5xx or any inconclusive answer keeps the
  /// server listed, because region/bot blocks must not hide a server
  /// that works from the user's phone. Provider/direct servers
  /// (MovieBox, NetMirror, HDHub4u, Play4u) are already
  /// availability-gated and are not probed here.
  ///
  /// Server numbers are NOT renumbered after filtering: Server 3
  /// must stay the config's third-ranked server even when a server
  /// above it is hidden for this title, so the number the user
  /// taps is the number that plays (2026-12-29). If every server is
  /// rejected/banned the result is EMPTY (finding 113): the
  /// player shows its unavailable view. The old behaviour put
  /// servers.first back — the very wrong-title/banned server
  /// that was just rejected — and auto-played it.
  static Future<List<StreamServer>> filterServersForTitle({
    required Movie movie,
    required List<StreamServer> servers,
    bool isTv = false,
    int season = 1,
    int episode = 1,
    bool probeEmbeds = true,
    bool isHindiAudio = false,
  }) async {
    if (servers.isEmpty) return servers;
    await ServerFailureMemory.ensureLoaded()
        .timeout(const Duration(seconds: 1), onTimeout: () {})
        .catchError((_) {});
    final mediaType = isTv ? 'tv' : 'movie';
    // Failure-memory scope (Finding 41): language mode + config
    // version, so a Hindi-mode failure does not hide the server
    // in English mode and a servers.json version bump ends old
    // per-title bans.
    final failureScope =
        '${isHindiAudio ? 'hi' : 'en'}|v${ServerConfigService.current.version}';
    var kept = servers
        .where((s) => !ServerFailureMemory.isFailed(
              mediaType: mediaType,
              tmdbId: movie.id,
              season: season,
              episode: episode,
              configId: s.configId,
              scope: failureScope,
            ))
        .toList();

    if (probeEmbeds && kept.length > 1) {
      final config = ServerConfigService.current;
      final embedServers = kept.where((s) {
        final entry = s.configId == null ? null : config.byId(s.configId!);
        return entry != null &&
            entry.isEmbed &&
            entry.id != 'play4u' &&
            // One-title Urdu exception: never probe-demote the
            // only source for that title below the visible cap.
            entry.id != 'vidsrc-buzz';
      }).toList();
      if (embedServers.isNotEmpty) {
        final results = await Future.wait<_ProbeVerdict>(
          embedServers.map((s) => _embedProbe(s.url, movie)),
        ).timeout(
          const Duration(milliseconds: 1800),
          onTimeout: () => List<_ProbeVerdict>.filled(
              embedServers.length, _ProbeVerdict.inconclusive),
        ).catchError(
          (_) => List<_ProbeVerdict>.filled(
              embedServers.length, _ProbeVerdict.inconclusive),
        );
        final deadIds = <String>{};
        final confirmedIds = <String>{};
        for (var i = 0; i < embedServers.length; i++) {
          final configId = embedServers[i].configId;
          if (configId == null) continue;
          if (results[i] == _ProbeVerdict.reject ||
              results[i] == _ProbeVerdict.rejectTitle) {
            deadIds.add(configId);
            ServerFailureMemory.recordFailure(
              mediaType: mediaType,
              tmdbId: movie.id,
              season: season,
              episode: episode,
              configId: configId,
              // A title-heading mismatch can be a false positive
              // (original/localized/episode heading the guard did
              // not know), and a hidden server can never clear
              // itself by playing — so it bans for 1 day, not 7
              // (Finding 41). Definite not-found/browser-block
              // rejects keep the 7-day default.
              days: results[i] == _ProbeVerdict.rejectTitle ? 1 : 7,
              scope: failureScope,
            );
          } else if (results[i] == _ProbeVerdict.ok) {
            confirmedIds.add(configId);
          }
        }
        if (deadIds.isNotEmpty) {
          kept = kept.where((s) => !deadIds.contains(s.configId)).toList();
        }
        // Confirmed-ok first, but ONLY inside the language band
        // (Finding 36): in English mode the Hindi tail (orderEnglish
        // >= 170, Play4u 200 last) must never jump to Server 1 just
        // because English embeds were inconclusive; in Hindi mode
        // Hindi-priority servers (orderHindi <= 110) must not be
        // pushed behind English embeds. Non-probed servers are
        // availability-gated providers / Play4u, already confirmed.
        final probedIds =
            embedServers.map((s) => s.configId).whereType<String>().toSet();
        bool isConfirmed(StreamServer s) =>
            s.configId == null ||
            !probedIds.contains(s.configId) ||
            confirmedIds.contains(s.configId);
        int band(StreamServer s) {
          final entry =
              s.configId == null ? null : config.byId(s.configId!);
          if (entry == null) return 0;
          if (isHindiAudio) return entry.orderHindi <= 110 ? 0 : 1;
          return entry.orderEnglish >= 170 ? 1 : 0;
        }

        // Ranking tier lock (Abdul phone test 2026-12-29): a
        // probe-confirmed BACKUP must never overtake the visible
        // top-5 ranking. Nxsha/APIPlayer pages name the title, so
        // confirmed-first promoted them to Server 3/5 ahead of
        // inconclusive Vidrift/OllyEmbed/VidSrc.pk and renumbering
        // hid the swap. Confirmed-first now applies only inside
        // a tier: visible 5, then named backups, then pool.
        int tier(StreamServer s) {
          final entry =
              s.configId == null ? null : config.byId(s.configId!);
          if (entry == null) return 2;
          final order = isHindiAudio ? entry.orderHindi : entry.orderEnglish;
          if (order <= 50) return 0;
          if (order <= (isHindiAudio ? 90 : 100)) return 1;
          return 2;
        }

        final indexed = [
          for (var i = 0; i < kept.length; i++) (i, kept[i]),
        ];
        indexed.sort((a, b) {
          final byBand = band(a.$2).compareTo(band(b.$2));
          if (byBand != 0) return byBand;
          final byTier = tier(a.$2).compareTo(tier(b.$2));
          if (byTier != 0) return byTier;
          final byConfirmed = (isConfirmed(a.$2) ? 0 : 1)
              .compareTo(isConfirmed(b.$2) ? 0 : 1);
          if (byConfirmed != 0) return byConfirmed;
          return a.$1.compareTo(b.$1);
        });
        kept = [for (final e in indexed) e.$2];
      }
    }

    return kept;
  }

  /// Three-state embed probe. [_ProbeVerdict.reject] only on a
  /// definite rejection: a not-found answer, a browser-block page
  /// ("open in Chrome" style), or a page that clearly names a
  /// different title than the movie's title (wrong movie).
  /// [_ProbeVerdict.ok] only when the page names the right title.
  /// Everything else (JS shell, brand only, region/bot answer,
  /// timeout) is inconclusive and fails open, just ranked behind
  /// confirmed servers. Visible text only for not-found/browser
  /// markers: script/style payloads are stripped first, because
  /// some players (Nxsha) carry a hidden "PAGE NOT FOUND" boundary
  /// in their JS bundle even when the player page itself is fine.
  static Future<_ProbeVerdict> _embedProbe(
      String rawUrl, Movie movie) async {
    try {
      final res = await http.get(
        Uri.parse(rawUrl.split('#').first),
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36',
        },
      ).timeout(const Duration(milliseconds: 2500));
      if (res.statusCode == 404 || res.statusCode == 410) {
        return _ProbeVerdict.reject;
      }
      if (res.statusCode != 200) return _ProbeVerdict.inconclusive;
      final candidates = TitleIdentityLogic.extractCandidates(res.body);
      final identity = TitleIdentityLogic.verdictForCandidates(
        movie.title,
        candidates,
        alsoExpectedTitles: [movie.originalTitle],
      );
      if (identity == TitleVerdict.mismatch) {
        return _ProbeVerdict.rejectTitle;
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
      if (markers.any(body.contains) ||
          TitleIdentityLogic.isBrowserBlocked(body)) {
        return _ProbeVerdict.reject;
      }
      return identity == TitleVerdict.match
          ? _ProbeVerdict.ok
          : _ProbeVerdict.inconclusive;
    } catch (_) {
      return _ProbeVerdict.inconclusive;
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

/// Embed probe outcome for one title (see
/// [StreamResolverService.filterServersForTitle]).
enum _ProbeVerdict { ok, reject, rejectTitle, inconclusive }
