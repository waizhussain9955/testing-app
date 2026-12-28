import '../server_config_service.dart';

/// Strict WebView navigation & ad-blocking guard for [PlayerScreen].
///
/// Validates URLs via [Uri.tryParse] and enforces exact domain/subdomain
/// boundaries rather than naive substring `contains` matching.
class AdBlockerService {
  static const Set<String> trustedDomains = {
    // Primary Stream Mirrors & Player Hosts
    'vidlink.pro',
    'vidfast.vc',
    'nxsha.space',
    'vidsrc.sh',
    'videasy.org',
    'vidsrc.buzz',
    // Disabled-but-known hosts stay trusted (Finding 37) so a
    // servers.json re-enable works without an app update.
    'vidzee.wtf',
    'vidsrc.cc',
    'multiembed.mov',
    // 2026-12-28 scorecard additions.
    'bingeapi.st',
    'streamflix.one',
    'xxiku.com',
    'embedmaster.link',
    'viduki.net',
    'vidcore.to',
    'vidup.to',
    'vidsrc.pm',
    'screenscape.me',
    'cloudnestra.com',
    'prorcp.com',
    'videasy.net',
    'streamingnow.mov',
    '2embed.cc',
    '2embed.org',
    '2embed.skin',
    'smashystream.com',
    'smashystream.xyz',
    'anyembed.xyz',
    'cinesrc.st',
    'superembed.stream',
    'embed.su',
    'jwplayer.com',
    'jwplatform.com',
    'cdn.jsdelivr.net',
    // NetMirror & CDN Hosts
    'net52.cc',
    'net77.cc',
    'imgcdn.kim',
    'freecdn4.top',
    'freecdn51.top',
    'subscdn.top',
    // Provider Hosts (MLSBD + HDHub4u)
    'mlsbd.co',
    'savelinks.me',
    'hdhubinfo.com',
    'hdhub4v.cc',
    'hubcdn.club',
    'hubcdn.fit',
    'hubcdn.ink',
    'hubcdn.pro',
    'hubcdn.wiki',
    'hubdrive.blog',
    'hubdrive.me',
    'hblinks.lol',
    'hblinks.pro',
    'hubcloud.ink',
    'hubcloud.dad',
    'hubcloud.fit',
    'hubcloud.club',
    'hubcloud.lol',
    '4khdhub.one',
    '4khdhub.lol',
    'hdplay4u.tv',
    'hdplay4u.net',
    'play4u.org',
    'playdrive.vip',
    'hdstream4u.com',
    'inventoryidea.com',
    'r2.dev',
    'workers.dev',
    'drive.google.com',
    'googleusercontent.com',
    'pixeldrain.com',
    'pixeldrain.dev',
    'fastdl.icu',
    'gdflix.cfd',
    'gamerxyt.com',
    // MovieBox / Hakuna Matata CDN
    'hakunaymatata.com',
    'movie-box.co',
    'aoneroom.com',
    'videodownloader.site',
  };

  static const List<String> _blockedHostKeywords = [
    'adsterra',
    'ad-maven',
    'admaven',
    'unlockr',
    'doubleclick',
    'googlesyndication',
    'googletagmanager',
    'googleadservices',
    'popads',
    'monetag',
    'propellerads',
    'exoclick',
    'trafficjunky',
    'hilltopads',
    'clickadu',
    'richpush',
    'linkvertise',
    'lootlinks',
    '1xbet',
    'melbet',
    'parimatch',
    'bet365',
    'mostbet',
    'linebet',
    '1win',
    'casino',
    'stripchat',
    'xvideos',
    'xnxx',
    'redtube',
    'youporn',
    'brazzers',
    'playboy',
    'porn',
    // Popunder / push / native ad networks seen on embed mirrors
    // (Smashy, 2Embed, MultiEmbed style first-click popunders).
    'popunder',
    'popcash',
    'adcash',
    'adskeeper',
    'mgid',
    'taboola',
    'outbrain',
    'revcontent',
    'adnow',
    'galaksion',
    'pushnami',
    'notix',
    'adpush',
    'inpagepush',
    'smartlink',
    'highperformanceformat',
    'effectivegatecpm',
    'profitableratecpm',
    'revenuecpmgate',
    'onclickads',
    'onclck',
    'clksite',
    'go2speed',
    'tsyndicate',
    'adexchangeclear',
    'vignette',
  ];

  /// Exact redirector / link-shortener hosts that only ever appear in
  /// the player as an ad click-through, never as a player or CDN.
  static const Set<String> _blockedDomains = {
    'bit.ly',
    'tinyurl.com',
    'cutt.ly',
    'ouo.io',
    'ouo.press',
    'shrinkme.io',
    'adf.ly',
    'linkvertise.com',
    'lootlinks.co',
    'loot-link.com',
    'exe.io',
    'gplinks.co',
    'za.gl',
    't.co',
  };

  static const List<String> _blockedSchemes = [
    'whatsapp',
    'tg',
    'intent',
    'market',
    'tel',
    'mailto',
    'sms',
  ];

  /// Returns true when [rawUrl] matches a known malicious scheme, ad network keyword,
  /// Static list plus hosts derived from the current remote
  /// servers.json (Finding 37): a server enabled or rotated by
  /// config alone must be trusted immediately, no APK needed.
  static Set<String> get effectiveTrustedDomains {
    final domains = {...trustedDomains};
    for (final entry in ServerConfigService.current.servers) {
      if (!entry.isVisible) continue;
      for (final template in [entry.movieUrlTemplate, entry.tvUrlTemplate]) {
        if (template == null || template.isEmpty) continue;
        final host = Uri.tryParse(template)?.host.toLowerCase();
        if (host != null && host.isNotEmpty) domains.add(host);
      }
    }
    return domains;
  }

  /// or executable `.apk` drop and must never load even inside an iframe.
  static bool isExplicitlyBlockedUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return true;

    final lower = trimmed.toLowerCase();
    if (lower == 'about:blank' || lower.startsWith('blob:')) {
      return false;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return true;

    final scheme = uri.scheme.toLowerCase();
    if (_blockedSchemes.contains(scheme)) return true;
    if (scheme != 'http' && scheme != 'https') return true;

    final host = uri.host.toLowerCase();
    if (host.isEmpty) return true;

    for (final bad in _blockedHostKeywords) {
      if (host.contains(bad)) return true;
    }
    for (final domain in _blockedDomains) {
      if (host == domain || host.endsWith('.$domain')) return true;
    }

    final path = uri.path.toLowerCase();
    // Executable / installer drops must never load, even in a subframe.
    if (path.endsWith('.apk') ||
        path.endsWith('.exe') ||
        path.endsWith('.msi') ||
        path.endsWith('.dmg') ||
        path.endsWith('.bat') ||
        path.endsWith('.scr')) {
      return true;
    }
    // Popunder loader scripts, wherever they are hosted. A real player
    // or stream CDN path never contains these markers.
    if (path.contains('popunder') || path.endsWith('/pop.js')) {
      return true;
    }
    return false;
  }

  /// Permits nested player `<iframe>` subframes (whose rotating video CDN domains vary
  /// across mirrors like VidLink, VidFast, EmbedSu) as long as they are valid HTTP(S)/blob
  /// URLs and do not match blocked ad/malware hosts or `.apk` drops.
  static bool isSafeSubframeUrl(String rawUrl) {
    return !isExplicitlyBlockedUrl(rawUrl);
  }

  /// Returns true only when [rawUrl] is a syntactically valid URL with an
  /// expected scheme and a hostname matching [trustedDomains] on exact domain
  /// or subdomain boundaries (never via arbitrary path/query substrings).
  static bool isTrustedNavigationUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;

    final lower = trimmed.toLowerCase();
    if (lower == 'about:blank' || lower.startsWith('blob:')) {
      return true;
    }

    if (isExplicitlyBlockedUrl(trimmed)) return false;

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;

    final host = uri.host.toLowerCase();
    if (host == '127.0.0.1' || host == 'localhost') {
      return true;
    }

    for (final domain in effectiveTrustedDomains) {
      if (host == domain || host.endsWith('.$domain')) {
        return true;
      }
    }

    return false;
  }

  /// Checks whether a URL looks like a direct downloadable media asset.
  static bool isDirectDownloadUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    if (!isTrustedNavigationUrl(rawUrl)) return false;
    final pathLower = uri.path.toLowerCase();
    final hostLower = uri.host.toLowerCase();
    return pathLower.endsWith('.mp4') ||
        pathLower.endsWith('.mkv') ||
        pathLower.contains('/api/file/') ||
        (pathLower.contains('/dl/') && uri.queryParameters.containsKey('link')) ||
        ((hostLower.endsWith('.r2.dev') || hostLower.endsWith('.workers.dev')) &&
            !pathLower.endsWith('.html'));
  }

  /// JavaScript ad-blocker & fullscreen sync script injected into WebView.
  ///
  /// Runs in the main frame only (cross-origin player iframes cannot be
  /// scripted, and no sandbox/stealth tricks are used because embed
  /// players detect and refuse those). It therefore stops what the
  /// main frame controls: popunders, click-catcher overlays, ad cards
  /// and banners, notification prompts and untrusted link/form exits.
  /// In-iframe pre-roll ads remain the navigation delegate's job.
  static String buildAdBlockScript({required bool preferHindiAudio}) {
    return '''
      (function() {
        // Lock the popup/dialog entry points so a later ad script
        // cannot restore the originals. Re-injection (page-started
        // AND page-finished) hits the non-configurable property and
        // is caught, leaving the first lock in place.
        var lockFn = function(name, fn) {
          try {
            // Accessor with an ignoring setter: an ad script trying
            // to restore the original silently fails instead of
            // throwing inside a strict-mode player bundle.
            Object.defineProperty(window, name, {
              get: function() { return fn; },
              set: function() {},
              configurable: false
            });
          } catch(e) {
            try { window[name] = fn; } catch(_) {}
          }
        };
        lockFn('open', function() {
          console.log('AdBlock: Blocked window.open'); return null;
        });
        lockFn('alert', function() {});
        lockFn('confirm', function() { return false; });
        lockFn('prompt', function() { return null; });

        var smTrusted = ${effectiveTrustedDomains.map((d) => "'$d'").toList()};
        var isUntrustedUrl = function(raw) {
          try {
            var parsed = new URL(raw, window.location.href);
            if (parsed.protocol !== 'http:' &&
                parsed.protocol !== 'https:') return true;
            var h = (parsed.hostname || '').toLowerCase();
            if (!h) return true;
            return !smTrusted.some(function(d) {
              return h === d || h.endsWith('.' + d);
            });
          } catch(e) { return true; }
        };

        // Push-notification style ad cards ("Trending now", "A special
        // offer for you"...) are injected into the page DOM by an outside
        // ad script (seen on hdplay4u.tv, 2026-12-18). They are not
        // navigations, so remove the cards themselves and stub the
        // notification / service-worker APIs they rely on.
        try {
          if (window.Notification) {
            window.Notification.requestPermission = function() {
              return Promise.resolve('denied');
            };
            try {
              Object.defineProperty(window.Notification, 'permission', {
                get: function() { return 'denied'; },
                configurable: true
              });
            } catch(e) {}
          }
        } catch(e) {}
        try {
          if (navigator.serviceWorker) {
            navigator.serviceWorker.register = function() {
              return Promise.reject(new Error('blocked'));
            };
          }
        } catch(e) {}
        try {
          if (window.PushManager && window.PushManager.prototype) {
            window.PushManager.prototype.subscribe = function() {
              return Promise.reject(new Error('blocked'));
            };
          }
        } catch(e) {}

        var adPhrases = [
          'trending now',
          'a special offer for you',
          'see what everyone is checking',
          "tap to see today's best deal",
          'tap to see todays best deal',
          'allow notifications',
          'enable notifications',
          'turn on notifications',
          'click allow to continue',
          'subscribe to notifications',
          'congratulations you won',
          'claim your prize',
          'click here to see your reward',
          'see your reward',
          '(1) congratulations',
          // Age-gate ad cards injected over embed players (Nxsha
          // 18+ popup, Abdul screenshot 2026-12-28). This is the
          // provider's ad, not the app's own parental PIN (Flutter
          // UI, never in this DOM), so removing the card is safe.
          'are you over 18',
          'age-restricted content',
          'confirm your age to continue',
          'verify your age to continue',
          'spin to win',
          // Fake captcha / security-check cards (Nxsha screenshots
          // 2026-12-28): an ad overlay, not a real verification the
          // user must complete to watch.
          'checking the security of connection',
          'needs to check the security',
          "i'm not a robot",
          'im not a robot',
          'confirm that you are over 18',
          "confirm that you're over 18",
          'click "allow" to view',
          'click allow to view the site',
          'you are lucky today',
          'spin and win',
          'huge prize',
          'you won',
          'claim now',
          '18+ only',
          'adults only'
        ];
        var adHostMarks = [
          'adsterra', 'ad-maven', 'admaven', 'unlockr', 'doubleclick',
          'googlesyndication', 'googletagmanager', 'monetag',
          'propellerads', 'popads', 'exoclick', 'hilltopads', 'clickadu',
          'popunder', 'popcash', 'adcash', 'adskeeper', 'mgid',
          'taboola', 'outbrain', 'revcontent', 'galaksion', 'pushnami',
          'notix', 'highperformanceformat', 'effectivegatecpm',
          'profitableratecpm', 'onclickads', 'bit.ly', 'cutt.ly',
          'ouo.io', 'linkvertise', 'lootlinks'
        ];
        var adMarkerRe =
          /(^|[-_ ])(ad|ads|advert|advertisement|banner|popunder|popup|push-notification)([-_ ]|\$)/i;
        var hasAdMarker = function(el) {
          try {
            return adMarkerRe.test(el.id || '') ||
                adMarkerRe.test(
                    (typeof el.className === 'string') ? el.className : '');
          } catch(e) { return false; }
        };
        // A container holding the video or real player controls is
        // never removed, whatever else it also holds.
        var holdsPlayer = function(el) {
          return !!(el.querySelector &&
              el.querySelector('video, button, select, input, textarea'));
        };
        var normalizeViewport = function() {
          try {
            var meta = document.querySelector('meta[name="viewport"]');
            if (!meta) {
              meta = document.createElement('meta');
              meta.setAttribute('name', 'viewport');
              if (document.head) document.head.appendChild(meta);
            }
            var want = 'width=device-width, initial-scale=1, ' +
                'maximum-scale=1, user-scalable=no, viewport-fit=cover';
            if (meta.getAttribute('content') !== want) {
              meta.setAttribute('content', want);
            }
          } catch(e) {}
        };
        var cleanupAds = function() {
          try {
            // Main-frame viewport lock: embed pages shipping a
            // desktop/zoomed viewport made the picture shake and
            // zoom on rotation.
            normalizeViewport();
            var genericPhrases = [
              'you won', 'claim now', '18+ only', 'adults only'
            ];
            var nodes = document.querySelectorAll('div, section, aside');
            for (var i = 0; i < nodes.length; i++) {
              var el = nodes[i];
              if (!el.parentElement) continue;
              // Player protection (Finding 42): a container holding
              // the video or a nested player iframe is never
              // removed on a phrase hit — rating/title/server-label
              // text inside a player wrapper can carry a generic
              // phrase. (Buttons alone do not protect the card
              // itself: age-gate/captcha ad cards have buttons.)
              if (el.querySelector &&
                  el.querySelector('video, iframe')) continue;
              // textContent, not innerText: this scan runs on a timer
              // during playback and innerText forces layout each pass.
              var txt = (el.textContent || '').toLowerCase();
              if (txt.length === 0 || txt.length > 320) continue;
              var hit = false;
              var genericOnly = true;
              for (var j = 0; j < adPhrases.length; j++) {
                if (txt.indexOf(adPhrases[j]) !== -1) {
                  hit = true;
                  if (genericPhrases.indexOf(adPhrases[j]) === -1) {
                    genericOnly = false;
                  }
                }
              }
              // Generic phrases alone ("you won", "18+ only") need a
              // second ad signal — an ad marker or overlay
              // positioning — before anything is removed.
              if (hit && genericOnly && !hasAdMarker(el)) {
                var epos = '';
                try {
                  epos = window.getComputedStyle(el).position || '';
                } catch(e) {}
                if (epos !== 'fixed' && epos !== 'absolute') {
                  hit = false;
                }
              }
              if (!hit && hasAdMarker(el) && !holdsPlayer(el) &&
                  !(el.querySelector && el.querySelector('iframe'))) {
                hit = true;
              }
              if (!hit) continue;
              // Remove the outermost small wrapper (the card), never a
              // container that also holds the player.
              var card = el;
              for (var up = 0; up < 4; up++) {
                var parent = card.parentElement;
                if (!parent || parent === document.body) break;
                // Never climb into a container holding the player
                // or real controls (play/quality buttons etc.).
                if (parent.querySelector &&
                    parent.querySelector(
                        'video, iframe, button, select, input, textarea')) {
                  break;
                }
                var ptxt = (parent.textContent || '');
                if (ptxt.length > 420) break;
                card = parent;
              }
              var cardParent = card.parentElement;
              if (cardParent) {
                cardParent.removeChild(card);
                // Dim backdrop that came with the card: a sibling
                // layer covering the screen with no video, frame or
                // controls of its own. Player wrappers hold at
                // least one of those, so they never match.
                var sibs = cardParent.children;
                for (var sb = 0; sb < sibs.length; sb++) {
                  var sib = sibs[sb];
                  if (!sib.querySelector) continue;
                  if (sib.querySelector(
                      'video, iframe, button, select, input, textarea')) {
                    continue;
                  }
                  if ((sib.textContent || '').trim().length > 30) continue;
                  var sr = sib.getBoundingClientRect();
                  if (sr.width >= (window.innerWidth || 0) * 0.85 &&
                      sr.height >= (window.innerHeight || 0) * 0.85) {
                    sib.style.pointerEvents = 'none';
                    sib.style.display = 'none';
                  }
                }
              }
            }
            var frames = document.querySelectorAll('iframe');
            // Largest-frame protection (Finding 43): real nested
            // players are commonly position:absolute inset:0
            // full-size frames on rotating untrusted hosts, and
            // loading-state players can be 0-height. The biggest
            // iframe on the page (and a sole iframe) is treated
            // as the player and never removed on size/position
            // alone; known ad hosts above still remove it.
            var biggestFrame = null;
            var biggestArea = 0;
            for (var bf = 0; bf < frames.length; bf++) {
              var br = frames[bf].getBoundingClientRect();
              var barea = br.width * br.height;
              if (barea > biggestArea) {
                biggestArea = barea;
                biggestFrame = frames[bf];
              }
            }
            for (var f = 0; f < frames.length; f++) {
              var fr = frames[f];
              var src = (fr.getAttribute('src') || '').toLowerCase();
              var bad = false;
              for (var k = 0; k < adHostMarks.length; k++) {
                if (src.indexOf(adHostMarks[k]) !== -1) { bad = true; break; }
              }
              if (!bad && src) {
                var rect = fr.getBoundingClientRect();
                // Tracking-pixel iframes and standard banner sizes on
                // an untrusted host are ads. A real nested player is
                // neither 1px nor an exact banner size, and a trusted
                // host is never touched here.
                var tiny = rect.width <= 2 || rect.height <= 2;
                // Tiny-frame grace: a loading player iframe can be
                // 0-height for a while. Only a frame that stays
                // tiny across scans for 10+ seconds (or a true
                // tracking pixel, tiny in both dimensions) counts.
                if (tiny &&
                    !(rect.width <= 2 && rect.height <= 2)) {
                  var tinySince = parseInt(
                      fr.getAttribute('data-sm-tiny-since') || '0', 10);
                  if (!tinySince) {
                    fr.setAttribute('data-sm-tiny-since',
                        String(Date.now()));
                    tiny = false;
                  } else if (Date.now() - tinySince < 10000) {
                    tiny = false;
                  }
                } else if (!tiny) {
                  fr.removeAttribute('data-sm-tiny-since');
                }
                var bannerSize =
                    (Math.abs(rect.width - 300) <= 4 &&
                        Math.abs(rect.height - 250) <= 4) ||
                    (Math.abs(rect.width - 728) <= 4 &&
                        Math.abs(rect.height - 90) <= 4) ||
                    (Math.abs(rect.width - 320) <= 4 &&
                        Math.abs(rect.height - 50) <= 4) ||
                    (Math.abs(rect.width - 468) <= 4 &&
                        Math.abs(rect.height - 60) <= 4) ||
                    (Math.abs(rect.width - 160) <= 4 &&
                        Math.abs(rect.height - 600) <= 4) ||
                    (Math.abs(rect.width - 300) <= 4 &&
                        Math.abs(rect.height - 600) <= 4);
                // Modal ad frame: fixed/absolute, half the screen or
                // wider, untrusted host. A real nested player sits
                // in normal flow (static) or on a trusted host.
                var fpos = '';
                try {
                  fpos = window.getComputedStyle(fr).position || '';
                } catch(e) {}
                // Modal shape alone is not proof of an ad (that is
                // exactly how inset:0 players look): require an
                // ad marker on the frame as a second signal.
                var modalAd = (fpos === 'fixed' || fpos === 'absolute') &&
                    rect.width >= (window.innerWidth || 0) * 0.5 &&
                    rect.height >= 150 && hasAdMarker(fr);
                var isPlayerFrame = fr === biggestFrame ||
                    frames.length === 1;
                if ((bannerSize ||
                        (!isPlayerFrame && (tiny || modalAd))) &&
                    isUntrustedUrl(src)) bad = true;
              }
              if (bad && fr.parentElement) {
                fr.parentElement.removeChild(fr);
              }
            }
            // Basketball / spin-wheel game overlays (VidZee-style
            // ad game over the player). Narrow: fixed/absolute,
            // high-z or ad-marked or untrusted link/frame, holds
            // canvas/iframe/img, game wording, and NO video and no
            // trusted player frame inside.
            var gameRe = /basketball|shoot|score|spin|wheel|slot/i;
            var gameNodes = document.querySelectorAll(
                'div, section, aside, a');
            for (var g = 0; g < gameNodes.length; g++) {
              var gel = gameNodes[g];
              if (!gel.parentElement || gel === document.body) continue;
              if (gel.getAttribute &&
                  gel.getAttribute('data-sm-blocked')) continue;
              if (gel.querySelector && gel.querySelector('video')) continue;
              var gtxt = (gel.textContent || '');
              if (gtxt.length > 500) continue;
              if (!gameRe.test(gtxt) &&
                  !gameRe.test(gel.innerHTML || '')) continue;
              if (!gel.querySelector ||
                  !gel.querySelector('canvas, iframe, img')) continue;
              var gframe = gel.querySelector('iframe');
              // Any trusted player frame inside protects the
              // whole container, even beside an ad frame.
              var gframes = gel.querySelectorAll('iframe');
              var hasTrustedFrame = false;
              for (var gf = 0; gf < gframes.length; gf++) {
                var gsrc = gframes[gf].getAttribute('src') || '';
                if (gsrc && !isUntrustedUrl(gsrc)) {
                  hasTrustedFrame = true;
                  break;
                }
              }
              if (hasTrustedFrame) continue;
              var gpos = gel.style &&
                  (gel.style.position === 'fixed' ||
                   gel.style.position === 'absolute');
              var gz = parseInt(
                  (gel.style && gel.style.zIndex) || '0', 10) || 0;
              if (!gpos || gz === 0) {
                try {
                  var cs = window.getComputedStyle(gel);
                  if (!gpos) {
                    gpos = cs.position === 'fixed' ||
                        cs.position === 'absolute';
                  }
                  if (gz === 0) gz = parseInt(cs.zIndex || '0', 10) || 0;
                } catch(e) {}
              }
              if (!gpos) continue;
              var guntrusted =
                  (gel.tagName === 'A' &&
                      isUntrustedUrl(gel.getAttribute('href') || '')) ||
                  (gframe && isUntrustedUrl(
                      gframe.getAttribute('src') || ''));
              if (gz < 1000 && !hasAdMarker(gel) && !guntrusted) continue;
              gel.setAttribute('data-sm-blocked', '1');
              gel.style.pointerEvents = 'none';
              gel.style.display = 'none';
            }
            // First-click click-catcher overlays and sticky banners.
            // Only inline-positioned or ad-marked candidates are even
            // measured, and anything holding the video, a nested
            // player iframe or real controls (play, quality, subtitle
            // buttons) is left exactly as it is.
            var vw = window.innerWidth || 0;
            var vh = window.innerHeight || 0;
            if (vw > 0 && vh > 0) {
              var cands = document.querySelectorAll('div, a, span, section');
              for (var c = 0; c < cands.length; c++) {
                var cand = cands[c];
                if (!cand.parentElement || cand === document.body) continue;
                if (cand.getAttribute &&
                    cand.getAttribute('data-sm-blocked')) continue;
                var inlinePos = cand.style &&
                    (cand.style.position === 'fixed' ||
                     cand.style.position === 'absolute');
                var marked = hasAdMarker(cand);
                var anchorBad = cand.tagName === 'A' &&
                    isUntrustedUrl(cand.getAttribute('href') || '');
                if (!inlinePos && !marked && !anchorBad) continue;
                if (cand.querySelector &&
                    cand.querySelector(
                        'video, iframe, button, select, input, textarea, svg')) {
                  continue;
                }
                var r = cand.getBoundingClientRect();
                if (r.width <= 0 || r.height <= 0) continue;
                var z = parseInt(
                    (cand.style && cand.style.zIndex) || '0', 10) || 0;
                var coversScreen =
                    r.width >= vw * 0.85 && r.height >= vh * 0.85;
                var stickyBar = r.width >= vw * 0.7 &&
                    r.height >= 30 && r.height <= 280 &&
                    (r.top <= 5 || r.bottom >= vh - 5);
                var txtLen = (cand.textContent || '').length;
                if (coversScreen && txtLen <= 120 &&
                    (z >= 10000 || marked || anchorBad)) {
                  // Invisible popunder layer over the player: the tap
                  // must reach the video, not the ad.
                  cand.setAttribute('data-sm-blocked', '1');
                  cand.style.pointerEvents = 'none';
                  cand.style.display = 'none';
                } else if (r.width >= 70 && r.width <= 300 &&
                    r.height >= 70 && r.height <= 300 &&
                    Math.abs(r.width - r.height) <= r.width * 0.35 &&
                    r.bottom >= vh - 40 &&
                    cand.querySelector &&
                    cand.querySelector('img, canvas') &&
                    (marked || anchorBad ||
                     /promo|reward|gift|prize|bonus|offer/i.test(
                         cand.innerHTML || ''))) {
                  // Large circular promo orb floating over the player
                  // controls (VidZee screenshot 2026-12-28). Narrow:
                  // fixed/absolute or ad-marked candidates only, no
                  // video/controls inside (checked above), promo
                  // wording or an untrusted link required.
                  cand.setAttribute('data-sm-blocked', '1');
                  cand.style.pointerEvents = 'none';
                  cand.style.display = 'none';
                } else if (stickyBar && (marked || anchorBad ||
                    (cand.querySelector &&
                     cand.querySelector('a[href]') &&
                     isUntrustedUrl(
                         cand.querySelector('a[href]')
                             .getAttribute('href') || '')))) {
                  cand.setAttribute('data-sm-blocked', '1');
                  cand.style.display = 'none';
                }
              }
            }
            // An untrusted link must not open a new window even if a
            // synthetic click slips past the click guard below.
            var links = document.querySelectorAll('a[target]');
            for (var l = 0; l < links.length; l++) {
              var t = (links[l].getAttribute('target') || '').toLowerCase();
              if ((t === '_blank' || t === '_new') &&
                  isUntrustedUrl(links[l].getAttribute('href') || '')) {
                links[l].removeAttribute('target');
              }
            }
          } catch(e) {}
        };
        cleanupAds();
        // This script is injected on page-started AND page-finished, so
        // register the timer/observer once per document; otherwise each
        // injection stacks another full-page scan during playback. The
        // observer also coalesces bursts (including the removals
        // cleanupAds itself makes) into one scheduled pass.
        if (!window.__smAdCleanup) {
          window.__smAdCleanup = true;
          setInterval(cleanupAds, 2000);
          try {
            var adScheduled = false;
            var adObserver = new MutationObserver(function() {
              if (adScheduled) return;
              adScheduled = true;
              setTimeout(function() {
                adScheduled = false;
                cleanupAds();
              }, 120);
            });
            var startObserving = function() {
              if (document.body) {
                adObserver.observe(document.body,
                    { childList: true, subtree: true });
              } else {
                setTimeout(startObserving, 300);
              }
            };
            startObserving();
          } catch(e) {}
        }

        if (!window.__smAdClickGuard) {
          window.__smAdClickGuard = true;
          document.addEventListener('click', function(e) {
            var target = e.target;
            while (target && target.tagName !== 'A' &&
                   target.tagName !== 'AREA') {
              target = target.parentElement;
            }
            if (target && (target.tagName === 'A' ||
                           target.tagName === 'AREA')) {
              var href = (target.getAttribute('href') || '').trim();
              if (href && isUntrustedUrl(href)) {
                e.preventDefault();
                e.stopPropagation();
                return false;
              }
            }
            var btn = e.target;
            while (btn && !(btn.getAttribute &&
                   btn.getAttribute('formaction'))) {
              btn = btn.parentElement;
            }
            if (btn && isUntrustedUrl(btn.getAttribute('formaction'))) {
              e.preventDefault();
              e.stopPropagation();
              return false;
            }
          }, true);
          document.addEventListener('submit', function(e) {
            var form = e.target;
            var action = form && form.getAttribute
                ? (form.getAttribute('action') || '') : '';
            if (action && isUntrustedUrl(action)) {
              e.preventDefault();
              e.stopPropagation();
              return false;
            }
          }, true);
        }

        var unmuteAllMedia = function() {
          try {
            var media = document.querySelectorAll('video, audio');
            for (var i = 0; i < media.length; i++) {
              media[i].muted = false;
              media[i].defaultMuted = false;
            }
          } catch(e) {}
        };
        window.addEventListener('click', unmuteAllMedia, { once: true });
        window.addEventListener('touchstart', unmuteAllMedia, { once: true });

        ${preferHindiAudio ? '''
        var trySelectHindiAudio = function() {
          var v = document.querySelector('video');
          if (v && v.audioTracks) {
            for (var i = 0; i < v.audioTracks.length; i++) {
              var track = v.audioTracks[i];
              var lang = (track.language || '').toLowerCase();
              var label = (track.label || '').toLowerCase();
              if (lang.includes('hi') || label.includes('hindi')) {
                track.enabled = true;
              }
            }
          }
        };
        setInterval(trySelectHindiAudio, 2000);
        ''' : ''}

        var handleFsChange = function() {
          try {
            var isFs = !!(document.fullscreenElement || document.webkitFullscreenElement || document.mozFullScreenElement);
            if (window.StreamMaxBridge) {
              window.StreamMaxBridge.postMessage(isFs ? 'ENTER_FULLSCREEN' : 'EXIT_FULLSCREEN');
            }
          } catch(e) {}
        };
        document.addEventListener('fullscreenchange', handleFsChange);
        document.addEventListener('webkitfullscreenchange', handleFsChange);
      })();
    ''';
  }
}
