import 'dart:convert';

/// One server entry from servers.json (repo root, fetched from GitHub).
///
/// Pure Dart on purpose (no Flutter/http imports) so the parsing and
/// ordering rules can be unit-tested with plain `dart` — see
/// tool/server_config_test.dart.
class ServerConfigEntry {
  final String id;
  final String label;
  final String? labelHindi;

  /// 'embed' = URL template filled in app; 'provider' = stream resolved
  /// by in-app provider code (MovieBox / NetMirror / HDHub4u).
  final String kind;
  final bool enabled;

  /// 'alive', 'slow' or 'dead'. Dead hides the server; slow pushes it
  /// a little further back (see [sortKey]).
  final String status;
  final int orderEnglish;
  final int orderHindi;
  final String quality;
  final String? movieUrlTemplate;
  final String? tvUrlTemplate;
  final String? notes;

  const ServerConfigEntry({
    required this.id,
    required this.label,
    this.labelHindi,
    required this.kind,
    this.enabled = true,
    this.status = 'alive',
    required this.orderEnglish,
    required this.orderHindi,
    this.quality = '1080p HD',
    this.movieUrlTemplate,
    this.tvUrlTemplate,
    this.notes,
  });

  bool get isVisible => enabled && status != 'dead';
  bool get isEmbed => kind == 'embed';

  String labelFor({required bool hindi}) =>
      hindi && labelHindi != null && labelHindi!.isNotEmpty
      ? labelHindi!
      : label;

  /// Lower sorts earlier. A 'slow' server is pushed 6 points back so a
  /// lagging backup never jumps ahead of a healthy one, while the
  /// spaced order numbers (10, 20, 30...) keep it from crossing a
  /// pinned position such as HD Hindi last in English mode (200). Orders are spaced 10 apart (5 for the buzz/screenscape slots, still > 6 apart from slow neighbours where it matters).
  int sortKey({required bool hindi}) =>
      (hindi ? orderHindi : orderEnglish) + (status == 'slow' ? 6 : 0);

  /// Fills {tmdb} {imdb} {season} {episode} {season2} {episode2}
  /// placeholders. Returns null when a needed value is missing or the
  /// template is absent/invalid, so callers skip the server instead of
  /// handing the player a broken URL.
  String? buildUrl({
    required int tmdbId,
    String? imdbId,
    bool isTv = false,
    int season = 1,
    int episode = 1,
  }) {
    final template = isTv ? tvUrlTemplate : movieUrlTemplate;
    if (template == null || template.isEmpty) return null;
    // Finding 125: template must identify the title (and episode
    // for TV); a static URL would play the same video everywhere,
    // and a movie template must not carry season/episode slots.
    if (!template.contains('{tmdb}') && !template.contains('{imdb}')) {
      return null;
    }
    if (isTv &&
        !template.contains('{season}') &&
        !template.contains('{season2}')) {
      return null;
    }
    if (isTv &&
        !template.contains('{episode}') &&
        !template.contains('{episode2}')) {
      return null;
    }
    if (!isTv &&
        (template.contains('{season}') ||
            template.contains('{season2}') ||
            template.contains('{episode}') ||
            template.contains('{episode2}'))) {
      return null;
    }
    if (template.contains('{imdb}') && (imdbId == null || imdbId.isEmpty)) {
      return null;
    }
    final url = template
        .replaceAll('{tmdb}', tmdbId.toString())
        .replaceAll('{imdb}', imdbId ?? '')
        .replaceAll('{season2}', season.toString().padLeft(2, '0'))
        .replaceAll('{episode2}', episode.toString().padLeft(2, '0'))
        .replaceAll('{season}', season.toString())
        .replaceAll('{episode}', episode.toString());
    if (url.contains('{') || url.contains('}')) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    return url;
  }
}

/// Parsed servers.json with defensive validation.
///
/// Rules (config must never break the app):
/// - Invalid JSON / wrong shape / no usable servers -> null, caller
///   keeps built-in defaults.
/// - Duplicate ids: first entry wins.
/// - Known ids with missing fields fall back to the built-in default
///   entry for that id, field by field.
/// - Known ids missing from the file entirely are backfilled from
///   defaults (finding 56): a truncated/partial servers.json must not
///   silently delete HD Hindi / MovieBox / backups. Hiding a known
///   server takes an explicit enabled=false or status=dead entry.
/// - One malformed entry never rejects the whole config: string
///   fields are soft-parsed and each entry parses in its own
///   try/catch.
/// - Unknown ids are accepted only as embeds with a URL template
///   (that is how a future backup server is added by config alone);
///   unknown providers are ignored because no in-app resolver exists.
/// - enabled=false or status=dead hides the server.
class ServerConfig {
  final int version;
  final List<ServerConfigEntry> servers;

  const ServerConfig({required this.version, required this.servers});

  ServerConfigEntry? byId(String id) {
    for (final s in servers) {
      if (s.id == id) return s;
    }
    return null;
  }

  bool isVisible(String id) => byId(id)?.isVisible ?? false;

  /// Visible servers in display order for the mode.
  List<ServerConfigEntry> ordered({required bool hindi}) {
    final visible = servers.where((s) => s.isVisible).toList();
    visible.sort((a, b) {
      final cmp = a.sortKey(hindi: hindi).compareTo(b.sortKey(hindi: hindi));
      if (cmp != 0) return cmp;
      return a.id.compareTo(b.id);
    });
    return visible;
  }

  /// Built-in defaults, identical to the shipped servers.json, so the
  /// app behaves the same offline / before the first fetch lands.
  static const ServerConfig defaults = ServerConfig(
    version: 2,
    servers: [
      ServerConfigEntry(
        id: 'bingeapi',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 10,
        orderHindi: 200,
        movieUrlTemplate: 'https://bingeapi.st/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://bingeapi.st/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'play4u',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 200,
        orderHindi: 10,
        movieUrlTemplate: 'https://play4u.org/{imdb}',
        tvUrlTemplate: 'https://play4u.org/series/{imdb}/s-{season2}/ep-{episode2}',
      ),
      ServerConfigEntry(
        id: 'streamflix',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 20,
        orderHindi: 210,
        movieUrlTemplate: 'https://embed.streamflix.one/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://embed.streamflix.one/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vumeto',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 210,
        orderHindi: 20,
        movieUrlTemplate: 'https://player.vumeto.live/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://player.vumeto.live/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidlink',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 30,
        orderHindi: 220,
        movieUrlTemplate: 'https://vidlink.pro/movie/{tmdb}?primaryColor=e50914',
        tvUrlTemplate: 'https://vidlink.pro/tv/{tmdb}/{season}/{episode}?primaryColor=e50914',
      ),
      ServerConfigEntry(
        id: 'vidrift',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 220,
        orderHindi: 30,
        movieUrlTemplate: 'https://embed.vidrift.net/embed/movie/{tmdb}',
      ),
      ServerConfigEntry(
        id: 'ollyembed',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 230,
        orderHindi: 40,
        movieUrlTemplate: 'https://ollyembed.pages.dev/movie/{tmdb}?server=06',
        tvUrlTemplate: 'https://ollyembed.pages.dev/tv/{tmdb}/{season}/{episode}?server=06',
      ),
      ServerConfigEntry(
        id: 'xpass',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 40,
        orderHindi: 230,
        movieUrlTemplate: 'https://play.xpass.top/e/movie/{tmdb}',
        tvUrlTemplate: 'https://play.xpass.top/e/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'beamcube',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 50,
        orderHindi: 240,
        movieUrlTemplate: 'https://embed.beamcube.top/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://embed.beamcube.top/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidsrc-pk',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 240,
        orderHindi: 50,
        movieUrlTemplate: 'https://embed.vidsrc.pk/movies/{tmdb}',
        tvUrlTemplate: 'https://embed.vidsrc.pk/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'flaxmovies',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 250,
        orderHindi: 60,
        movieUrlTemplate: 'https://flaxmovies.xyz/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://flaxmovies.xyz/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidfast',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 60,
        orderHindi: 250,
        movieUrlTemplate: 'https://player.vidfast.vc/movie/{tmdb}',
        tvUrlTemplate: 'https://player.vidfast.vc/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'apiplayer',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 260,
        orderHindi: 70,
        movieUrlTemplate: 'https://apiplayer.ru/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://apiplayer.ru/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'hexa',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 70,
        orderHindi: 260,
        movieUrlTemplate: 'https://hexa.su/watch/movie/{tmdb}',
        tvUrlTemplate: 'https://hexa.su/watch/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'cinemaos',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 80,
        orderHindi: 270,
        movieUrlTemplate: 'https://cinemaos.tech/player/{tmdb}',
        tvUrlTemplate: 'https://cinemaos.tech/player/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'nxsha',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 270,
        orderHindi: 80,
        movieUrlTemplate: 'https://web.nxsha.app/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://web.nxsha.app/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidmeth',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 90,
        orderHindi: 280,
        movieUrlTemplate: 'https://vidmeth.pro/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://vidmeth.pro/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'zxcstream',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 280,
        orderHindi: 90,
        movieUrlTemplate: 'https://zxcstream.cc/player/movie/{tmdb}',
        tvUrlTemplate: 'https://zxcstream.cc/player/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidly',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 100,
        orderHindi: 290,
        movieUrlTemplate: 'https://vidly.pro/movie/{tmdb}',
        tvUrlTemplate: 'https://vidly.pro/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: '2embed',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        enabled: false,
        orderEnglish: 110,
        orderHindi: 110,
        movieUrlTemplate: 'https://www.2embed.cc/embed/{tmdb}',
        tvUrlTemplate: 'https://www.2embed.cc/embedtv/{tmdb}?s={season}&e={episode}',
      ),
      ServerConfigEntry(
        id: 'embedmaster',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        status: 'slow',
        orderEnglish: 115,
        orderHindi: 115,
        movieUrlTemplate: 'https://embedmaster.link/movie/{tmdb}',
        tvUrlTemplate: 'https://embedmaster.link/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'hdhub4u',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'provider',
        orderEnglish: 120,
        orderHindi: 120,
        quality: 'Hindi Watch Online',
      ),
      ServerConfigEntry(
        id: 'moviebox',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'provider',
        orderEnglish: 125,
        orderHindi: 125,
        quality: '720p / 1080p HD',
      ),
      ServerConfigEntry(
        id: 'multiembed',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        enabled: false,
        status: 'slow',
        orderEnglish: 130,
        orderHindi: 130,
        movieUrlTemplate: 'https://multiembed.mov/?video_id={tmdb}&tmdb=1',
        tvUrlTemplate: 'https://multiembed.mov/?video_id={tmdb}&tmdb=1&s={season}&e={episode}',
      ),
      ServerConfigEntry(
        id: 'netmirror',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'provider',
        orderEnglish: 135,
        orderHindi: 135,
      ),
      ServerConfigEntry(
        id: 'screenscape',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 140,
        orderHindi: 140,
        movieUrlTemplate: 'https://screenscape.me/embed?type=movie&imdb={imdb}',
        tvUrlTemplate: 'https://screenscape.me/embed?type=tv&imdb={imdb}&s={season}&e={episode}',
      ),
      ServerConfigEntry(
        id: 'smashy',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        status: 'dead',
        orderEnglish: 145,
        orderHindi: 145,
        movieUrlTemplate: 'https://embed.smashystream.com/movie/{tmdb}',
        tvUrlTemplate: 'https://embed.smashystream.com/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidcore',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 150,
        orderHindi: 150,
        movieUrlTemplate: 'https://vidcore.to/movie/{tmdb}',
        tvUrlTemplate: 'https://vidcore.to/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'videasy',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 155,
        orderHindi: 155,
        movieUrlTemplate: 'https://player.videasy.org/movie/{tmdb}',
        tvUrlTemplate: 'https://player.videasy.org/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidsrc-buzz',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        enabled: false,
        orderEnglish: 160,
        orderHindi: 160,
        movieUrlTemplate: 'https://vidsrc.buzz/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://vidsrc.buzz/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidsrc-cc',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        enabled: false,
        orderEnglish: 165,
        orderHindi: 165,
        movieUrlTemplate: 'https://vidsrc.cc/v2/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://vidsrc.cc/v2/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidsrc-pm',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        status: 'dead',
        orderEnglish: 170,
        orderHindi: 170,
        movieUrlTemplate: 'https://vidsrc.pm/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://vidsrc.pm/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidsrc-sh',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 175,
        orderHindi: 175,
        movieUrlTemplate: 'https://vidsrc.sh/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://vidsrc.sh/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'viduki1',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        status: 'dead',
        orderEnglish: 180,
        orderHindi: 180,
        movieUrlTemplate: 'https://www.viduki.net/1/movie/{tmdb}',
        tvUrlTemplate: 'https://www.viduki.net/1/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'viduki2',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        status: 'dead',
        orderEnglish: 185,
        orderHindi: 185,
        movieUrlTemplate: 'https://www.viduki.net/2/movie/{tmdb}',
        tvUrlTemplate: 'https://www.viduki.net/2/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidup',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        orderEnglish: 190,
        orderHindi: 190,
        movieUrlTemplate: 'https://vidup.to/movie/{tmdb}',
        tvUrlTemplate: 'https://vidup.to/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'vidzee',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        enabled: false,
        orderEnglish: 195,
        orderHindi: 195,
        movieUrlTemplate: 'https://player.vidzee.wtf/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://player.vidzee.wtf/embed/tv/{tmdb}/{season}/{episode}',
      ),
      ServerConfigEntry(
        id: 'xxiku',
        label: 'HD Server',
        labelHindi: 'HD Hindi Server',
        kind: 'embed',
        enabled: false,
        orderEnglish: 200,
        orderHindi: 200,
        movieUrlTemplate: 'https://player.xxiku.com/embed/movie/{tmdb}',
        tvUrlTemplate: 'https://player.xxiku.com/embed/tv/{tmdb}/{season}/{episode}',
      ),
    ],
  );

  /// Whether a cached config may still be used (finding 57): it must
  /// carry a save timestamp no older than [maxAge], have been saved
  /// by this app version, and not predate the built-in defaults'
  /// config version. Legacy caches without metadata are rejected so
  /// an app update's new defaults are never overridden forever by a
  /// cache of unknown age. Pure for tool tests.
  static bool isCacheUsable({
    required int cachedVersion,
    required int? savedAtMs,
    required int? savedAppVersionCode,
    required int currentAppVersionCode,
    required int nowMs,
    Duration maxAge = const Duration(days: 7),
  }) {
    if (cachedVersion < defaults.version) return false;
    if (savedAtMs == null || savedAppVersionCode == null) return false;
    if (savedAppVersionCode != currentAppVersionCode) return false;
    final ageMs = nowMs - savedAtMs;
    if (ageMs < 0) return false;
    return ageMs <= maxAge.inMilliseconds;
  }

  static ServerConfig? tryParse(String raw) {
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final rawServers = decoded['servers'];
      if (rawServers is! List || rawServers.isEmpty) return null;
      final version = decoded['version'] is num
          ? (decoded['version'] as num).toInt()
          : 1;
      // Soft string parse: a wrong-typed field (e.g. label: 123 from
      // a hand edit) falls back instead of throwing away every good
      // entry in the file (finding 56).
      String? softString(Object? value) => value is String ? value : null;
      final seen = <String>{};
      final entries = <ServerConfigEntry>[];
      for (final item in rawServers) {
        // Per-entry guard: one bad entry is skipped, the rest parse.
        try {
          if (item is! Map) continue;
          final map = item.map((k, v) => MapEntry(k.toString(), v));
          final id = softString(map['id'])?.trim() ?? '';
          if (id.isEmpty || !seen.add(id)) continue;
          final fallback = defaults.byId(id);
          var kind =
              softString(map['kind'])?.trim().toLowerCase() ??
              fallback?.kind ??
              'embed';
          // Finding 125: unknown kind falls back, never silently
          // makes a known server vanish / unknown one appear.
          if (kind != 'embed' && kind != 'provider') {
            kind = fallback?.kind ?? 'embed';
            if (fallback == null) continue;
          }
          final movieTemplate =
              softString(map['movieUrlTemplate']) ??
              fallback?.movieUrlTemplate;
          final tvTemplate =
              softString(map['tvUrlTemplate']) ?? fallback?.tvUrlTemplate;
          // Unknown provider: no resolver in app, cannot ever play.
          if (fallback == null && kind != 'embed') continue;
          // Unknown embed without any template: nothing to open.
          if (fallback == null &&
              (movieTemplate == null || movieTemplate.isEmpty) &&
              (tvTemplate == null || tvTemplate.isEmpty)) {
            continue;
          }
          int orderValue(String key, int? fallbackValue) {
            final v = map[key];
            if (v is num) return v.toInt();
            return fallbackValue ?? 50;
          }

          final statusRaw =
              (softString(map['status']) ?? fallback?.status ?? 'alive')
                  .trim()
                  .toLowerCase();
          final labelRaw = softString(map['label'])?.trim();
          entries.add(
            ServerConfigEntry(
              id: id,
              label: (labelRaw != null && labelRaw.isNotEmpty)
                  ? labelRaw
                  : (fallback?.label ?? id),
              labelHindi:
                  softString(map['labelHindi']) ?? fallback?.labelHindi,
              kind: kind,
              enabled: map['enabled'] is bool
                  ? map['enabled'] as bool
                  : (fallback?.enabled ?? true),
              // Finding 125: unknown status keeps fallback status,
              // never resurrects a dead server as alive.
              status: const {'alive', 'slow', 'dead'}.contains(statusRaw)
                  ? statusRaw
                  : (fallback?.status ?? 'dead'),
              orderEnglish: orderValue('orderEnglish', fallback?.orderEnglish),
              orderHindi: orderValue('orderHindi', fallback?.orderHindi),
              quality:
                  softString(map['quality']) ??
                  fallback?.quality ??
                  '1080p HD',
              movieUrlTemplate: movieTemplate,
              tvUrlTemplate: tvTemplate,
              notes: softString(map['notes']),
            ),
          );
        } catch (_) {
          continue;
        }
      }
      if (entries.isEmpty) return null;
      // A config that hides every server it lists would empty the
      // list; treat it as invalid and keep defaults instead. Checked
      // before backfill so an explicit hide-all cannot be undone by
      // resurrecting omitted defaults.
      if (!entries.any((e) => e.isVisible)) return null;
      // Backfill omitted known ids from defaults (finding 56): a
      // partial file (health-bot truncation, manual edit keeping
      // only 2-3 entries) must not delete the remaining known
      // servers. Only an explicit enabled=false / status=dead
      // entry hides a known server.
      final presentIds = entries.map((e) => e.id).toSet();
      for (final known in defaults.servers) {
        if (!presentIds.contains(known.id)) entries.add(known);
      }
      return ServerConfig(version: version, servers: entries);
    } catch (_) {
      return null;
    }
  }
}
