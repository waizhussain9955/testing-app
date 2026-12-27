import 'dart:convert';

import 'package:http/http.dart' as http;

/// TEST-ONLY diagnostic (2026-12-28): probes the current MovieBox
/// mobile-BFF route from the phone itself (Pakistan IP), unsigned /
/// guest only — no signature forging, no extracted keys.
///
/// Why: the old H5 route now returns a ~23s legacy-notice dummy.
/// Reverse engineering of the updated MovieBox app (v4.0.05) showed a
/// new route: /wefeed-mobile-bff/ on api3-api8.aoneroom.com +
/// api.inmoviebox.com, play via subject-api/play-info/v2, rich
/// identity headers, gateway signing of unproven enforcement.
/// From cloud the gate rejects at the region layer (403), so only a
/// phone-side probe can prove whether unsigned/guest calls pass.
///
/// Fixed test title: Minnal Murali [Hindi], expected full runtime
/// 2:39:20 (159 min). Success = stream duration near full runtime,
/// not the 23s dummy. This probe never replaces the production
/// route; it only reports.
class MovieBoxProbeService {
  static const List<String> _hosts = [
    'api6.aoneroom.com',
    'api3.aoneroom.com',
    'api5.aoneroom.com',
    'api.inmoviebox.com',
  ];

  static const String _testTitle = 'Minnal Murali';
  static const String _knownSubjectId = '6623782241665698472';
  static const int _expectedRuntimeMinutes = 159;
  static const Duration _timeout = Duration(seconds: 10);

  static Map<String, String> _identityHeaders(String? guestToken) {
    return {
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36',
      'Accept': 'application/json, text/plain, */*',
      'Content-Type': 'application/json',
      'X-VersionCode': '50020142',
      'X-Country': 'PK',
      'X-Language': 'en',
      'X-Model': 'Android',
      'X-Client-Info': json.encode({
        'timezone': 'Asia/Karachi',
        'versionCode': 50020142,
        'versionName': '4.0.05.1217.03',
        'packageName': 'com.community.oneroom',
        'platform': 'android',
        'country': 'PK',
        'language': 'en',
      }),
      if (guestToken != null && guestToken.isNotEmpty)
        'Authorization': 'Bearer $guestToken',
    };
  }

  static String _snippet(String body, [int max = 300]) {
    final clean = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return clean.length <= max ? clean : '${clean.substring(0, max)}...';
  }

  /// Captures a server-issued guest token from the x-user response
  /// header when present. The value is never written to the report.
  static String? _guestTokenFrom(http.Response res) {
    final xUser = res.headers['x-user'];
    if (xUser == null || xUser.isEmpty) return null;
    try {
      final parsed = json.decode(xUser);
      if (parsed is Map) {
        final tok = parsed['token']?.toString();
        if (tok != null && tok.isNotEmpty) return tok;
      }
    } catch (_) {}
    return null;
  }

  static void _collectStreamFacts(
    dynamic node,
    List<String> urls,
    List<double> durations,
    List<int> sizes,
    List<bool> signCookieSeen,
  ) {
    if (node is Map) {
      for (final entry in node.entries) {
        final key = entry.key.toString().toLowerCase();
        final value = entry.value;
        if (key == 'signcookie' &&
            value != null &&
            value.toString().isNotEmpty) {
          signCookieSeen.add(true);
        }
        if ((key == 'url' || key == 'playurl' || key == 'downloadurl') &&
            value is String &&
            value.startsWith('http')) {
          urls.add(value);
        }
        if (key.contains('duration') || key == 'length') {
          final parsed =
              value is num ? value.toDouble() : double.tryParse('$value');
          if (parsed != null && parsed > 0) {
            durations.add(parsed > 20000 ? parsed / 1000 : parsed);
          }
        }
        if (key == 'size') {
          final parsed = int.tryParse('$value');
          if (parsed != null && parsed > 0) sizes.add(parsed);
        }
        _collectStreamFacts(value, urls, durations, sizes, signCookieSeen);
      }
    } else if (node is List) {
      for (final item in node) {
        _collectStreamFacts(item, urls, durations, sizes, signCookieSeen);
      }
    }
  }

  static String _redactUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return '(unparseable url)';
    final path = uri.path.length > 60
        ? '${uri.path.substring(0, 60)}...'
        : uri.path;
    return '${uri.scheme}://${uri.host}$path'
        '${uri.hasQuery ? '?(query hidden)' : ''}';
  }

  /// Runs config -> search -> play-info and returns a screenshot-able
  /// plain-text report. Bounded: at most 4 config calls (stops at the
  /// first non-region-blocked host), 1 search, 1 play-info, 1 HEAD.
  /// Stops immediately on HTTP 429.
  static Future<String> runProbe() async {
    final lines = <String>[
      'Server Probe (TEST) — MovieBox naya route',
      'Title: $_testTitle [Hindi], expected $_expectedRuntimeMinutes min',
      'Unsigned/guest only, phone se test',
      '',
    ];
    String? guestToken;
    String? chosenHost;

    // Step 1: app/config/v2 per host until one is not region-blocked.
    for (final host in _hosts) {
      final uri = Uri.https(host, '/wefeed-mobile-bff/app/config/v2');
      try {
        final res = await http
            .get(uri, headers: _identityHeaders(guestToken))
            .timeout(_timeout);
        guestToken ??= _guestTokenFrom(res);
        lines.add('1) config $host -> HTTP ${res.statusCode}');
        lines.add('   ${_snippet(res.body, 160)}');
        if (res.statusCode == 429) {
          lines.add('429 rate limit — probe rok diya.');
          return lines.join('\n');
        }
        final regionBlocked = res.statusCode == 403 &&
            res.body.contains('not available in current region');
        if (!regionBlocked) {
          chosenHost = host;
          break;
        }
      } catch (e) {
        lines.add('1) config $host -> ERROR $e');
      }
    }
    chosenHost ??= _hosts.first;
    lines.add('Chosen host: $chosenHost');
    lines.add(
      guestToken != null
          ? 'Guest token: server se mila (value hidden)'
          : 'Guest token: nahi mila',
    );
    lines.add('');

    // Step 2: search POST for the test title.
    var subjectId = _knownSubjectId;
    var subjectSource = 'known id (search se nahi mila)';
    try {
      final uri =
          Uri.https(chosenHost, '/wefeed-mobile-bff/subject-api/search/v2');
      final res = await http
          .post(
            uri,
            headers: _identityHeaders(guestToken),
            body: utf8.encode(json.encode({
              'keyword': _testTitle,
              'page': 1,
              'perPage': 10,
              'subjectType': 0,
            })),
          )
          .timeout(_timeout);
      guestToken ??= _guestTokenFrom(res);
      lines.add('2) search POST $chosenHost -> HTTP ${res.statusCode}');
      lines.add('   ${_snippet(res.body)}');
      if (res.statusCode == 429) {
        lines.add('429 rate limit — probe rok diya.');
        return lines.join('\n');
      }
      if (res.statusCode == 200) {
        final parsed = json.decode(res.body);
        dynamic items;
        if (parsed is Map) {
          final data = parsed['data'];
          if (data is Map) items = data['items'];
        }
        if (items is List) {
          for (final item in items) {
            if (item is Map &&
                (item['title'] ?? '')
                    .toString()
                    .toLowerCase()
                    .contains('minnal')) {
              final sid = item['subjectId']?.toString();
              if (sid != null && sid.isNotEmpty) {
                subjectId = sid;
                subjectSource = 'search result: ${item['title']}';
                break;
              }
            }
          }
        }
      }
    } catch (e) {
      lines.add('2) search POST $chosenHost -> ERROR $e');
    }
    lines.add('subjectId: $subjectId ($subjectSource)');
    lines.add('');

    // Step 3: play-info/v2 for the subject.
    try {
      final uri = Uri.https(
        chosenHost,
        '/wefeed-mobile-bff/subject-api/play-info/v2',
        {'subjectId': subjectId, 'se': '0', 'ep': '0'},
      );
      final res = await http
          .get(uri, headers: _identityHeaders(guestToken))
          .timeout(_timeout);
      lines.add('3) play-info $chosenHost -> HTTP ${res.statusCode}');
      if (res.statusCode == 429) {
        lines.add('429 rate limit — probe rok diya.');
        return lines.join('\n');
      }
      lines.add('   ${_snippet(res.body)}');
      if (res.statusCode != 200) {
        lines.add('');
        lines.add(
          'VERDICT: play-info nahi khula (HTTP ${res.statusCode}). '
          'Agar error signature/token ka hai to gate band hai; '
          'region error hai to ye host Pakistan ke liye nahi.',
        );
        return lines.join('\n');
      }

      final parsed = json.decode(res.body);
      final urls = <String>[];
      final durations = <double>[];
      final sizes = <int>[];
      final signCookieSeen = <bool>[];
      _collectStreamFacts(parsed, urls, durations, sizes, signCookieSeen);
      lines.add('Stream URLs mile: ${urls.length}');
      for (final url in urls.take(3)) {
        lines.add('   ${_redactUrl(url)}');
      }
      lines.add(
        'signCookie: ${signCookieSeen.isNotEmpty ? 'present (value hidden)' : 'not seen'}',
      );
      if (durations.isNotEmpty) {
        final best = durations.reduce((a, b) => a > b ? a : b);
        lines.add(
          'Duration fields (sec): '
          '${durations.map((d) => d.round()).join(', ')}',
        );
        lines.add('');
        if (best >= _expectedRuntimeMinutes * 60 * 0.5) {
          lines.add(
            'VERDICT: FULL movie jitni duration mili '
            '(${(best / 60).round()} min) — naya route phone se khulta hai!',
          );
        } else if (best < 300) {
          lines.add(
            'VERDICT: sirf ${best.round()} second — ye wahi dummy notice hai, '
            'gate ne asal stream nahi di.',
          );
        } else {
          lines.add(
            'VERDICT: duration ${(best / 60).round()} min — na full, na dummy; '
            'screenshot bhej do, phir decide karenge.',
          );
        }
        return lines.join('\n');
      }
      if (sizes.isNotEmpty) {
        final biggest = sizes.reduce((a, b) => a > b ? a : b);
        lines.add(
          'Size fields: sab se bara ${(biggest / (1024 * 1024)).toStringAsFixed(1)} MB',
        );
      }
      if (urls.isNotEmpty) {
        // No duration evidence: one HEAD for content-length.
        try {
          final head = await http
              .head(
                Uri.parse(urls.first),
                headers: _identityHeaders(guestToken),
              )
              .timeout(_timeout);
          final length = head.headers['content-length'];
          lines.add(
            'HEAD stream -> HTTP ${head.statusCode}, '
            'content-length: ${length ?? 'unknown'}',
          );
          final bytes = int.tryParse(length ?? '');
          lines.add('');
          if (bytes != null && bytes < 12 * 1024 * 1024) {
            lines.add(
              'VERDICT: file bohat chhoti hai — dummy notice lagta hai.',
            );
          } else if (bytes != null) {
            lines.add(
              'VERDICT: bari file mili (${(bytes / (1024 * 1024)).round()} MB) '
              '— full movie ho sakti hai, screenshot bhej do.',
            );
          } else {
            lines.add(
              'VERDICT: URL mila lekin duration/size confirm nahi — '
              'screenshot bhej do.',
            );
          }
        } catch (e) {
          lines.add('HEAD stream -> ERROR $e');
          lines.add('');
          lines.add(
            'VERDICT: URL mila lekin check nahi ho saka — screenshot bhej do.',
          );
        }
        return lines.join('\n');
      }
      lines.add('');
      lines.add(
        'VERDICT: play-info khula lekin stream URL nahi mila — '
        'screenshot bhej do.',
      );
      return lines.join('\n');
    } catch (e) {
      lines.add('3) play-info $chosenHost -> ERROR $e');
      lines.add('');
      lines.add('VERDICT: play-info tak pohanch nahi hui — screenshot bhej do.');
      return lines.join('\n');
    }
  }
}
