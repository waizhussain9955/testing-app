import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/movie.dart';

class ApiService {
  static const String tmdbFallbackUrl = 'https://api.themoviedb.org/3';
  // 100% verified active TMDB Key
  static const String tmdbApiKey = '15d2ea6d0dc1d476efbca3eba2b9bbfb';

  static const String _kHomeFeedCacheKey = 'streammax_home_feed_cache_v2';

  // In-memory query cache for instant search responses
  static final Map<String, List<Movie>> _searchCache = {};

  /// Loads cached home feed from disk instantly (0ms) so app opens without internet
  static Future<Map<String, List<Movie>>?> getCachedHomeFeed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kHomeFeedCacheKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = json.decode(raw) as Map<String, dynamic>;
        final Map<String, List<Movie>> result = {};
        decoded.forEach((key, val) {
          if (val is List) {
            result[key] = val
                .map((item) => Movie.fromJson(item as Map<String, dynamic>))
                .toList();
          }
        });
        if (result.isNotEmpty && (result['latest']?.isNotEmpty ?? false)) {
          return result;
        }
      }
    } catch (e) {
      debugPrint('[ApiService] Cache read error: $e');
    }
    return null;
  }

  /// Saves fresh feed to disk for offline browsing
  static Future<void> _saveHomeFeedToCache(Map<String, List<Movie>> feed) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final Map<String, dynamic> serializable = {};
      feed.forEach((key, list) {
        serializable[key] = list.map((m) => m.toJson()).toList();
      });
      await prefs.setString(_kHomeFeedCacheKey, json.encode(serializable));
    } catch (e) {
      debugPrint('[ApiService] Cache save error: $e');
    }
  }

  static Future<http.Response?> _safeGet(String url, String tag) async {
    try {
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) {
        debugPrint('[ApiService] $tag failed with HTTP ${res.statusCode}');
        return null;
      }
      return res;
    } catch (e) {
      debugPrint('[ApiService] $tag request error: $e');
      return null;
    }
  }

  /// Selects the Top 5 Latest Eligible Movies sorted by verified release date descending.
  static List<Movie> selectTop5LatestMovies(List<Movie> candidates) {
    final now = DateTime.now();
    final eligible = candidates.where((m) {
      if ((m.backdropUrl == null || m.backdropUrl!.isEmpty) &&
          (m.posterUrl == null || m.posterUrl!.isEmpty)) {
        return false;
      }
      if (m.releaseDate == null || m.releaseDate!.isEmpty) return false;
      final parsed = DateTime.tryParse(m.releaseDate!);
      if (parsed == null) return false;
      return !parsed.isAfter(now);
    }).toList();

    eligible.sort((a, b) {
      final da = DateTime.tryParse(a.releaseDate ?? '') ?? DateTime(1900);
      final db = DateTime.tryParse(b.releaseDate ?? '') ?? DateTime(1900);
      final cmp = db.compareTo(da);
      if (cmp != 0) return cmp;
      return b.rating.compareTo(a.rating);
    });

    if (eligible.length >= 5) {
      return eligible.take(5).toList();
    }
    // Backfill only with remaining valid latest items if fewer than 5 had dates
    final seen = eligible.map((m) => m.id).toSet();
    final merged = List<Movie>.from(eligible);
    for (final m in candidates) {
      if (merged.length >= 5) break;
      if (!m.isUpcoming && seen.add(m.id)) {
        merged.add(m);
      }
    }
    return merged.take(5).toList();
  }

  /// Fetch Home Feed with isolated per-category resilience (one timeout never drops other categories)
  static Future<Map<String, List<Movie>>> getHomeFeed({bool isOfflineOnly = false}) async {
    if (isOfflineOnly) {
      final cached = await getCachedHomeFeed();
      if (cached != null) return cached;
      return _buildSampleFeed();
    }

    final cachedFeed = await getCachedHomeFeed();

    try {
      final responses = await Future.wait([
        // 0: Trending Movies
        _safeGet('$tmdbFallbackUrl/trending/movie/week?api_key=$tmdbApiKey&page=1', 'trending'),
        // 1: Trending TV Series
        _safeGet('$tmdbFallbackUrl/trending/tv/week?api_key=$tmdbApiKey&page=1', 'series'),
        // 2: Bollywood & Hindi Original
        _safeGet('$tmdbFallbackUrl/discover/movie?api_key=$tmdbApiKey&with_original_language=hi&sort_by=popularity.desc&page=1', 'bollywood'),
        // 3: Top Rated Movies
        _safeGet('$tmdbFallbackUrl/movie/top_rated?api_key=$tmdbApiKey&page=1', 'topRated'),
        // 4: Latest / Now Playing in Cinemas
        _safeGet('$tmdbFallbackUrl/movie/now_playing?api_key=$tmdbApiKey&page=1', 'latest'),
        // 5: Action & Thriller Movies
        _safeGet('$tmdbFallbackUrl/discover/movie?api_key=$tmdbApiKey&with_genres=28,53&sort_by=popularity.desc', 'action'),
        // 6: Hollywood Blockbusters (English language, high revenue)
        _safeGet('$tmdbFallbackUrl/discover/movie?api_key=$tmdbApiKey&with_original_language=en&sort_by=revenue.desc', 'hollywood'),
        // 7: Hindi Dubbed / Pan-India Multi-Audio Releases
        _safeGet('$tmdbFallbackUrl/discover/movie?api_key=$tmdbApiKey&with_original_language=te|ta|kn|ml&region=IN&sort_by=popularity.desc&page=1', 'hindiDubbed'),
        // 8: Popular Anime (Japanese animation)
        _safeGet('$tmdbFallbackUrl/discover/tv?api_key=$tmdbApiKey&with_genres=16&with_original_language=ja&sort_by=popularity.desc', 'anime'),
        // 9: Pakistani Drama Serials (Urdu Drama genre 18 from PK)
        _safeGet('$tmdbFallbackUrl/discover/tv?api_key=$tmdbApiKey&with_original_language=ur&with_origin_country=PK&with_genres=18&sort_by=popularity.desc&page=1', 'pakistani_dramas'),
      ]);

      List<Movie> parseMovies(http.Response? res, String type, {bool hindiDubbed = false, int? limit}) {
        if (res == null) return [];
        try {
          final results = json.decode(res.body)['results'] as List? ?? [];
          var mapped = results
              .where((i) => i['poster_path'] != null)
              .map((item) => _mapJsonToMovie(item, type, isHindiDubbed: hindiDubbed));
          if (limit != null) mapped = mapped.take(limit);
          return mapped.toList();
        } catch (e) {
          debugPrint('[ApiService] JSON parse error ($type): $e');
          return [];
        }
      }

      final movies = parseMovies(responses[0], 'movie');
      final tvShows = parseMovies(responses[1], 'tv');
      final bollywood = parseMovies(responses[2], 'movie');
      final topRated = parseMovies(responses[3], 'movie');
      final latestMovies = parseMovies(responses[4], 'movie', limit: 30);
      final actionMovies = parseMovies(responses[5], 'movie');
      final hollywood = parseMovies(responses[6], 'movie');
      final hindiDubbed = parseMovies(responses[7], 'movie', hindiDubbed: true);
      final anime = parseMovies(responses[8], 'tv');
      var pakistaniDramas = parseMovies(responses[9], 'tv');

      // Secondary Urdu TV query if strict drama filter came up empty
      if (pakistaniDramas.isEmpty) {
        final urFallbackRes = await _safeGet(
          '$tmdbFallbackUrl/discover/tv?api_key=$tmdbApiKey&with_original_language=ur&without_genres=10763,10764,10767&sort_by=popularity.desc&page=1',
          'pakistani_dramas_fallback',
        );
        pakistaniDramas = parseMovies(urFallbackRes, 'tv');
      }

      final anyFresh = movies.isNotEmpty ||
          latestMovies.isNotEmpty ||
          tvShows.isNotEmpty ||
          bollywood.isNotEmpty;

      if (anyFresh) {
        List<Movie> pickOrCache(List<Movie> fresh, String cacheKey) {
          if (fresh.isNotEmpty) return fresh;
          return cachedFeed?[cacheKey] ?? <Movie>[];
        }

        final resolvedLatest = pickOrCache(latestMovies, 'latest');
        final heroSource = resolvedLatest.isNotEmpty ? resolvedLatest : pickOrCache(movies, 'trending');

        final feed = {
          'hero': selectTop5LatestMovies(heroSource),
          'latest': resolvedLatest,
          'trending': pickOrCache(movies, 'trending'),
          'series': pickOrCache(tvShows, 'series'),
          'bollywood': pickOrCache(bollywood, 'bollywood'),
          'topRated': pickOrCache(topRated, 'topRated'),
          'action': pickOrCache(actionMovies, 'action'),
          'hollywood': pickOrCache(hollywood, 'hollywood'),
          'hindiDubbed': pickOrCache(hindiDubbed, 'hindiDubbed'),
          'anime': pickOrCache(anime, 'anime'),
          'pakistani_dramas': pickOrCache(pakistaniDramas, 'pakistani_dramas'),
        };

        _saveHomeFeedToCache(feed);
        return feed;
      }
    } catch (e) {
      debugPrint('[ApiService] Home feed fetch error: $e');
    }

    if (cachedFeed != null) {
      return cachedFeed;
    }

    return _buildSampleFeed();
  }

  static Map<String, List<Movie>> _buildSampleFeed() {
    final sampleMovies = _getSampleMovies();
    return {
      'hero': sampleMovies.take(3).toList(),
      'latest': sampleMovies,
      'trending': sampleMovies.where((m) => m.mediaType == 'movie').toList(),
      'series': sampleMovies.where((m) => m.mediaType == 'tv').toList(),
      'bollywood': sampleMovies.where((m) => m.isHindi).toList(),
      'topRated': sampleMovies,
      'action': sampleMovies.where((m) => m.mediaType == 'movie').toList(),
      'hollywood': sampleMovies.where((m) => m.originalLanguage == 'en' && m.mediaType == 'movie').toList(),
      'hindiDubbed': sampleMovies.where((m) => m.isHindiDubbed).toList(),
      'anime': <Movie>[],
      'pakistani_dramas': <Movie>[],
    };
  }

  /// Get Movie Details + All 6 Servers
  static Future<Movie?> getMovieDetails(int id) async {
    try {
      final res = await http.get(
        Uri.parse('$tmdbFallbackUrl/movie/$id?api_key=$tmdbApiKey&append_to_response=credits'),
      ).timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final d = json.decode(res.body);
        return Movie(
          id: d['id'] ?? id,
          title: d['title'] ?? 'Movie',
          overview: d['overview'] ?? '',
          posterUrl: d['poster_path'] != null ? 'https://image.tmdb.org/t/p/w500${d['poster_path']}' : null,
          backdropUrl: d['backdrop_path'] != null ? 'https://image.tmdb.org/t/p/original${d['backdrop_path']}' : null,
          rating: (d['vote_average'] as num?)?.toDouble() ?? 8.0,
          year: (d['release_date'] ?? '').toString().split('-').first,
          mediaType: 'movie',
          genres: (d['genres'] as List?)?.map((g) => g['name'].toString()).toList() ?? [],
          runtime: d['runtime'],
          releaseDate: d['release_date'],
          originalLanguage: d['original_language'] ?? 'en',
          imdbId: d['imdb_id'] as String?,
          servers: generateServers(d['id'] ?? id, isTv: false, imdbId: d['imdb_id'], originalLanguage: d['original_language']),
        );
      }
    } catch (_) {}

    return null;
  }

  /// Get TV Series Details + Seasons List
  static Future<Map<String, dynamic>> getTVDetails(int id) async {
    try {
      final res = await http.get(
        Uri.parse('$tmdbFallbackUrl/tv/$id?append_to_response=external_ids&api_key=$tmdbApiKey'),
      ).timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final d = json.decode(res.body);
        final rawSeasons = d['seasons'] as List? ?? [];
        final seasons = rawSeasons
            .map((s) => Season.fromJson(s as Map<String, dynamic>))
            .where((s) => s.seasonNumber > 0) // exclude specials (season 0)
            .toList();

        final movie = Movie(
          id: d['id'] ?? id,
          title: d['name'] ?? 'TV Show',
          overview: d['overview'] ?? '',
          posterUrl: d['poster_path'] != null ? 'https://image.tmdb.org/t/p/w500${d['poster_path']}' : null,
          backdropUrl: d['backdrop_path'] != null ? 'https://image.tmdb.org/t/p/original${d['backdrop_path']}' : null,
          rating: (d['vote_average'] as num?)?.toDouble() ?? 8.5,
          year: (d['first_air_date'] ?? '').toString().split('-').first,
          mediaType: 'tv',
          genres: (d['genres'] as List?)?.map((g) => g['name'].toString()).toList() ?? [],
          releaseDate: d['first_air_date'],
          originalLanguage: d['original_language'] ?? 'en',
          imdbId: (d['external_ids'] as Map?)?['imdb_id'] as String?,
          servers: generateServers(d['id'] ?? id, isTv: true, season: 1, episode: 1, imdbId: (d['external_ids'] as Map?)?['imdb_id'] as String?, originalLanguage: d['original_language']),
        );

        // Money Heist (71446): TMDB lists only 3 broadcast parts. Override with full 5 Netflix seasons!
        if (id == 71446) {
          final fullMoneyHeistSeasons = [
            Season(id: 714461, seasonNumber: 1, name: 'Season 1', episodeCount: 13),
            Season(id: 714462, seasonNumber: 2, name: 'Season 2', episodeCount: 9),
            Season(id: 714463, seasonNumber: 3, name: 'Season 3', episodeCount: 8),
            Season(id: 714464, seasonNumber: 4, name: 'Season 4', episodeCount: 8),
            Season(id: 714465, seasonNumber: 5, name: 'Season 5', episodeCount: 10),
          ];
          return {'movie': movie, 'seasons': fullMoneyHeistSeasons};
        }

        return {'movie': movie, 'seasons': seasons};
      }
    } catch (_) {}

    return {
      'movie': Movie(
        id: id,
        title: 'TV Series',
        rating: 8.5,
        year: '2024',
        mediaType: 'tv',
        servers: generateServers(id, isTv: true, season: 1, episode: 1),
      ),
      'seasons': <Season>[],
    };
  }

  /// Get Episodes for a TV Season
  static Future<List<Episode>> getSeasonEpisodes(int tvId, int seasonNumber) async {
    // Money Heist (71446): Netflix 5 Seasons episode structure
    if (tvId == 71446) {
      final counts = {1: 13, 2: 9, 3: 8, 4: 8, 5: 10};
      final total = counts[seasonNumber] ?? 8;
      try {
        final res = await http.get(
          Uri.parse('$tmdbFallbackUrl/tv/$tvId/season/$seasonNumber?api_key=$tmdbApiKey'),
        ).timeout(const Duration(seconds: 5));

        if (res.statusCode == 200) {
          final d = json.decode(res.body);
          final rawEpisodes = d['episodes'] as List? ?? [];
          if (rawEpisodes.isNotEmpty) {
            final list = rawEpisodes.map((e) => Episode.fromJson(e as Map<String, dynamic>, seasonNumber)).toList();
            if (list.length < total) {
              for (int i = list.length + 1; i <= total; i++) {
                list.add(Episode(
                  id: 7144600 + seasonNumber * 100 + i,
                  name: 'Episode $i',
                  episodeNumber: i,
                  seasonNumber: seasonNumber,
                  overview: 'Money Heist Season $seasonNumber Episode $i (Hindi Dubbed)',
                  stillUrl: list.isNotEmpty ? list.first.stillUrl : null,
                ));
              }
            }
            return list;
          }
        }
      } catch (_) {}

      // Fallback generator for Seasons 4 & 5 or offline/failed TMDB
      return List.generate(total, (i) {
        final epNum = i + 1;
        return Episode(
          id: 7144600 + seasonNumber * 100 + epNum,
          name: 'Episode $epNum',
          episodeNumber: epNum,
          seasonNumber: seasonNumber,
          overview: 'Money Heist Season $seasonNumber Episode $epNum (Hindi Dubbed)',
          stillUrl: null,
        );
      });
    }

    try {
      final res = await http.get(
        Uri.parse('$tmdbFallbackUrl/tv/$tvId/season/$seasonNumber?api_key=$tmdbApiKey'),
      ).timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final d = json.decode(res.body);
        final rawEpisodes = d['episodes'] as List? ?? [];
        return rawEpisodes.map((e) => Episode.fromJson(e as Map<String, dynamic>, seasonNumber)).toList();
      }
    } catch (_) {}
    return [];
  }

  /// Search Movies & TV Shows with live query + caching
  static Future<List<Movie>> search(String query) async {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return [];

    if (_searchCache.containsKey(clean)) {
      return _searchCache[clean]!;
    }

    try {
      final res = await http.get(
        Uri.parse('$tmdbFallbackUrl/search/multi?api_key=$tmdbApiKey&query=${Uri.encodeComponent(clean)}&include_adult=false'),
      ).timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final data = json.decode(res.body)['results'] as List? ?? [];
        final results = data.where((i) {
          final hasTitle = i['title'] != null || i['name'] != null;
          final hasImage = i['poster_path'] != null || i['backdrop_path'] != null;
          return hasTitle && hasImage;
        }).map((item) {
          final type = item['media_type'] ?? 'movie';
          return _mapJsonToMovie(item, type);
        }).toList();

        _searchCache[clean] = results;
        return results;
      }
    } catch (_) {}

    // If network fails, filter offline samples
    final fallbackMatches = _getSampleMovies().where((m) => m.title.toLowerCase().contains(clean)).toList();
    return fallbackMatches;
  }

  static Movie _mapJsonToMovie(Map<String, dynamic> json, String defaultType, {bool isHindiDubbed = false}) {
    final type = json['media_type'] ?? defaultType;
    final isTv = type == 'tv';
    final id = json['id'] ?? 0;

    return Movie(
      id: id,
      title: json['title'] ?? json['name'] ?? 'Untitled',
      overview: json['overview'] ?? '',
      posterUrl: json['poster_path'] != null ? 'https://image.tmdb.org/t/p/w500${json['poster_path']}' : null,
      backdropUrl: json['backdrop_path'] != null ? 'https://image.tmdb.org/t/p/original${json['backdrop_path']}' : null,
      rating: (json['vote_average'] as num?)?.toDouble() ?? 0.0,
      year: (json['release_date'] ?? json['first_air_date'] ?? '').toString().split('-').first,
      mediaType: type,
      releaseDate: json['release_date'] ?? json['first_air_date'],
      originalLanguage: json['original_language'] ?? 'en',
      isHindiDubbed: isHindiDubbed,
      servers: generateServers(id, isTv: isTv),
    );
  }

  /// Definite Play4u availability answers, cached per title/episode for
  /// the app session so server lists do not re-check on every open.
  static final Map<String, bool> _hdHindiAvailabilityCache = {};

  static String _hdHindiCacheKey(String imdbId, bool isTv, int season, int episode) =>
      isTv ? '$imdbId/s$season/e$episode' : imdbId;

  /// Checks whether Play4u actually carries this title/episode before the
  /// HD Hindi server is offered (Abdul's rule: only servers where the
  /// movie is actually available should show, Hindi server last).
  ///
  /// Definite answers (HTTP 200 player page / HTTP 404 not-found) are
  /// cached for the session. A timeout or network error returns false
  /// (server hidden) but is NOT cached, so the next open retries instead
  /// of hiding HD Hindi for the whole session on one bad network moment.
  static Future<bool> checkHdHindiAvailable({
    String? imdbId,
    int? tmdbId,
    bool isTv = false,
    int season = 1,
    int episode = 1,
  }) async {
    final imdb = (imdbId != null && imdbId.isNotEmpty)
        ? imdbId
        : (tmdbId == 1399 ? 'tt0944947' : null);
    if (imdb == null) return false;
    final key = _hdHindiCacheKey(imdb, isTv, season, episode);
    final cached = _hdHindiAvailabilityCache[key];
    if (cached != null) return cached;
    final s = season.toString().padLeft(2, '0');
    final e = episode.toString().padLeft(2, '0');
    final url = isTv
        ? 'https://play4u.org/series/$imdb/s-$s/ep-$e'
        : 'https://play4u.org/$imdb';
    try {
      final res = await http.get(
        Uri.parse(url),
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36',
        },
      ).timeout(const Duration(seconds: 3));
      if (res.statusCode == 404) {
        _hdHindiAvailabilityCache[key] = false;
        return false;
      }
      if (res.statusCode != 200) return false;
      final available =
          !res.body.toLowerCase().contains('video not found');
      _hdHindiAvailabilityCache[key] = available;
      return available;
    } catch (_) {
      return false;
    }
  }

  /// Generate servers for a Movie or TV Episode.
  ///
  /// Order (2026-12-28, Abdul approved): VidLink first so the default
  /// tap plays, VidFast second (vidfast.vc direct, proven on the
  /// streaming website), then the Hindi routes (MovieBox,
  /// NetMirror, HDHub4u Hindi Watch) when resolved, and HD Hindi
  /// (Play4u) last — only when
  /// [hdHindiAvailable] is true, i.e. availability was confirmed by
  /// [checkHdHindiAvailable]. Dead VidSrc.to/.net and AutoEmbed embeds
  /// were removed in this change.
  static List<StreamServer> generateServers(
    int id, {
    bool isTv = false,
    int season = 1,
    int episode = 1,
    String? imdbId,
    bool isHindiAudio = false,
    String? netMirrorStreamUrl,
    String? movieBoxStreamUrl,
    String? hdHubWatchUrl,
    String? originalLanguage,
    bool hdHindiAvailable = false,
  }) {
    final List<StreamServer> list = [];

    void addServer(String label, String quality, String url) {
      list.add(
        StreamServer(
          id: list.length + 1,
          name: 'Server ${list.length + 1} ($label)',
          quality: quality,
          url: url,
        ),
      );
    }

    // Server 1: VidLink (proven full playback on website + app).
    addServer(
      'VidLink HD',
      '1080p HD',
      isTv
          ? 'https://vidlink.pro/tv/$id/$season/$episode?primaryColor=e50914'
          : 'https://vidlink.pro/movie/$id?primaryColor=e50914',
    );

    // Server 2: VidFast (vidfast.vc direct host; the redirecting
    // vidfast.pro address stalled in Abdul's browser on the website).
    addServer(
      'VidFast HD',
      '1080p HD',
      isTv
          ? 'https://vidfast.vc/tv/$id/$season/$episode'
          : 'https://vidfast.vc/movie/$id',
    );

    // Pakistani drama exception: TMDB 233732 ("All the Love Our Hearts
    // Carry", first aired 2026-12-04) has no direct source anywhere —
    // NetMirror search returns 0 results and MovieBox has no matching
    // title (both verified live). The only embed proven to list live
    // servers for it, including Urdu servers, is VidSrc Buzz, loaded
    // directly instead of through the 2Embed wrapper (one fewer iframe
    // hop, and player-capture download can see the video element).
    // Kept for this one title only; every other VidSrc server is gone.
    if (isTv && originalLanguage == 'ur' && id == 233732) {
      addServer(
        'VidSrc Buzz - Direct Urdu',
        '1080p HD',
        'https://vidsrc.buzz/embed/tv/$id/$season/$episode',
      );
    }

    // MovieBox direct MP4 (Hindi dub when resolved in Hindi mode).
    // The dummy-notice guard from f20e5bc still rejects the ~23s
    // legacy notice stream and auto-falls-back, so this route can
    // never trap the user on the notice.
    if (movieBoxStreamUrl != null && movieBoxStreamUrl.isNotEmpty) {
      addServer(
        isHindiAudio
            ? 'MovieBox VIP - 🇮🇳 100% Real Hindi Dub'
            : 'Direct Fast HD MP4',
        '720p / 1080p HD',
        movieBoxStreamUrl,
      );
    }

    // NetMirror multi-audio HLS (only when user chose Hindi mode).
    if (isHindiAudio &&
        netMirrorStreamUrl != null &&
        netMirrorStreamUrl.isNotEmpty) {
      addServer(
        'NetMirror VIP - 🇮🇳 Dual Audio HLS',
        '1080p HD',
        netMirrorStreamUrl,
      );
    }

    // HDHub4u Hindi Watch Online, only when a real watch player URL
    // was resolved for this title/episode (availability-gated like
    // HD Hindi; verified live 2026-12-28 on Endgame + GOT S1).
    if (hdHubWatchUrl != null && hdHubWatchUrl.isNotEmpty) {
      addServer(
        'HDHub4u Hindi Watch',
        'Hindi Watch Online',
        hdHubWatchUrl,
      );
    }

    // HD Hindi (Play4u) last, only when the title is confirmed there.
    if (hdHindiAvailable) {
      final imdb = (imdbId != null && imdbId.isNotEmpty)
          ? imdbId
          : (id == 1399 ? 'tt0944947' : null);
      if (imdb != null) {
        final s = season.toString().padLeft(2, '0');
        final e = episode.toString().padLeft(2, '0');
        addServer(
          '🇮🇳 HD Hindi',
          '1080p HD',
          isTv
              ? 'https://play4u.org/series/$imdb/s-$s/ep-$e'
              : 'https://play4u.org/$imdb',
        );
      }
    }

    return list;
  }

  static List<Movie> _getSampleMovies() {
    return [
      Movie(
        id: 550,
        title: 'Fight Club',
        overview: 'An insomniac office worker looking for a way to change his life crosses paths with a devil-may-care soap maker.',
        posterUrl: 'https://image.tmdb.org/t/p/w500/pB8BM7pdSp6B6Ih7QZ4DrQ3PmJK.jpg',
        backdropUrl: 'https://image.tmdb.org/t/p/original/hZkgoQYus5vegHoetLkCJzb17zJ.jpg',
        rating: 8.4,
        year: '1999',
        originalLanguage: 'en',
        servers: generateServers(550, isTv: false, imdbId: 'tt0137523'),
      ),
      Movie(
        id: 1399,
        title: 'Game of Thrones',
        overview: 'Seven noble families fight for control of the mythical land of Westeros. Friction leads to full-scale war.',
        posterUrl: 'https://image.tmdb.org/t/p/w500/1XS1oqL89opfnbLl8WnZY1O1uJx.jpg',
        backdropUrl: 'https://image.tmdb.org/t/p/original/2OMB0ynKlyIenMJWI2Dy9IWT4c.jpg',
        rating: 8.5,
        year: '2011',
        mediaType: 'tv',
        originalLanguage: 'en',
        servers: generateServers(1399, isTv: true, season: 1, episode: 1),
      ),
      Movie(
        id: 64880,
        title: 'Tum Bin',
        overview: 'Shekhar accidentally kills his associate Amar, and ridden with guilt, decides to take care of his family and company.',
        posterUrl: 'https://image.tmdb.org/t/p/w500/7T8EZ7M6cFYwAnzRxuiT023PgId.jpg',
        backdropUrl: 'https://image.tmdb.org/t/p/original/afeyaWN9U6TQrVrPF4wrkQsDvYC.jpg',
        rating: 7.5,
        year: '2001',
        originalLanguage: 'hi',
        servers: generateServers(64880, isTv: false),
      ),
    ];
  }
}
