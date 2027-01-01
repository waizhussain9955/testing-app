import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'server_config.dart';

/// TV ads, controlled from the backend (servers.json `ads.tv`).
///
/// Safety rules so remote focus and current behaviour never break:
/// - Default OFF with no unit ids: nothing initialises, nothing
///   shows, layout is identical to before.
/// - The banner sits outside the focus tree (ExcludeFocus +
///   IgnorePointer), so D-pad navigation can never land on it.
/// - Interstitial shows at most once per cooldown (backend-set,
///   default 10 minutes, persisted across restarts) and only when
///   one is already loaded; it never blocks navigation.
/// - The AdMob App ID must be in AndroidManifest (one build);
///   the backend controls switches and unit ids only.
class TvAds {
  TvAds._();
  static final TvAds instance = TvAds._();

  bool _initialised = false;
  bool _initialising = false;
  InterstitialAd? _interstitial;
  DateTime? _interstitialLoadedAt;
  bool _loadingInterstitial = false;
  bool _showing = false;
  bool playerActive = false;
  bool _scheduleStarted = false;
  int _scheduledShown = 0;
  final List<Timer> _scheduleTimers = [];

  TvAdsConfig get _ads => TvServerConfigService.current.ads;

  Future<bool> ensureInitialised() async {
    if (_initialised) return true;
    if (_initialising || !_ads.anyOn) return false;
    _initialising = true;
    try {
      await TvServerConfigService.ensureLoaded();
      if (!_ads.anyOn) return false;
      await MobileAds.instance.initialize();
      _initialised = true;
      return true;
    } catch (_) {
      return false;
    } finally {
      _initialising = false;
    }
  }

  void preloadInterstitial() {
    if (!_ads.interstitialOn ||
        _interstitial != null ||
        _loadingInterstitial) {
      return;
    }
    _loadingInterstitial = true;
    ensureInitialised().then((ok) {
      if (!ok) {
        _loadingInterstitial = false;
        return;
      }
      InterstitialAd.load(
        adUnitId: _ads.interstitialUnitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (ad) {
            _interstitial = ad;
            _interstitialLoadedAt = DateTime.now();
            _loadingInterstitial = false;
          },
          onAdFailedToLoad: (_) {
            _loadingInterstitial = false;
          },
        ),
      );
    });
  }

  /// Backend schedule (ads.tv.schedule, else shared
  /// ads.mobile.schedule): e.g. 20 and 70 minutes, max 2.
  /// Ships disabled; timers only, no focus or layout change.
  void startSchedule() {
    if (_scheduleStarted) return;
    _scheduleStarted = true;
    TvServerConfigService.ensureLoaded().then((_) {
      if (!_ads.scheduleOn) return;
      preloadInterstitial();
      final times = _ads.scheduleAdTimesMinutes
          .take(_ads.scheduleMaxAdsPerSession);
      for (final minutes in times) {
        _scheduleTimers.add(Timer(Duration(minutes: minutes), () {
          if (_scheduledShown < _ads.scheduleMaxAdsPerSession) {
            maybeShowInterstitial(scheduled: true);
          }
        }));
      }
    });
  }

  /// Fire-and-forget: shows only a ready ad past its cooldown.
  Future<void> maybeShowInterstitial({bool scheduled = false}) async {
    if (!_ads.interstitialOn || _showing) return;
    if (scheduled && playerActive) {
      // Never interrupt playback: retry lightly until player closes.
      Timer(const Duration(seconds: 60), () {
        if (_ads.scheduleOn) maybeShowInterstitial(scheduled: true);
      });
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt('tv_ad_last_interstitial');
      if (!scheduled && last != null) {
        final gap = DateTime.now().millisecondsSinceEpoch - last;
        if (gap <
            Duration(minutes: _ads.interstitialCooldownMinutes)
                .inMilliseconds) {
          preloadInterstitial();
          return;
        }
      }
    } catch (_) {}
    final ad = _interstitial;
    final stale = _interstitialLoadedAt == null ||
        DateTime.now().difference(_interstitialLoadedAt!) >
            const Duration(minutes: 50);
    if (ad == null || stale) {
      ad?.dispose();
      _interstitial = null;
      _interstitialLoadedAt = null;
      preloadInterstitial();
      return;
    }
    _interstitial = null;
    _interstitialLoadedAt = null;
    _showing = true;
    var done = false;
    void finish() {
      if (done) return;
      done = true;
      _showing = false;
      ad.dispose();
      preloadInterstitial();
    }

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdShowedFullScreenContent: (_) {
        if (scheduled) _scheduledShown++;
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setInt(
                  'tv_ad_last_interstitial',
                  DateTime.now().millisecondsSinceEpoch,
                ))
            .catchError((_) => false);
      },
      onAdDismissedFullScreenContent: (_) => finish(),
      onAdFailedToShowFullScreenContent: (_, __) => finish(),
    );
    try {
      await ad.show();
    } catch (_) {
      finish();
    }
  }
}

/// Bottom banner for the home screen. Collapses to nothing while
/// ads are off or no ad has loaded, so the home layout is
/// unchanged until a real ad arrives.
class TvBannerAd extends StatefulWidget {
  const TvBannerAd({super.key});

  @override
  State<TvBannerAd> createState() => _TvBannerAdState();
}

class _TvBannerAdState extends State<TvBannerAd> {
  BannerAd? _ad;
  bool _loaded = false;
  Timer? _retryTimer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    await TvServerConfigService.ensureLoaded();
    if (!mounted) return;
    TvAds.instance.preloadInterstitial();
    TvAds.instance.startSchedule();
    if (!TvServerConfigService.current.ads.bannerOn) return;
    final ok = await TvAds.instance.ensureInitialised();
    if (!ok || !mounted || _ad != null) return;
    _ad = BannerAd(
      adUnitId: TvServerConfigService.current.ads.bannerUnitId,
      size: AdSize.leaderboard,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) {
          if (mounted) setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, _) {
          ad.dispose();
          _ad = null;
          _retryTimer = Timer(const Duration(seconds: 60), () {
            if (mounted) _start();
          });
        },
      ),
    )..load();
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded || _ad == null) return const SizedBox.shrink();
    return ExcludeFocus(
      child: IgnorePointer(
        child: Container(
          alignment: Alignment.center,
          margin: const EdgeInsets.only(top: 10),
          width: _ad!.size.width.toDouble(),
          height: _ad!.size.height.toDouble(),
          child: AdWidget(ad: _ad!),
        ),
      ),
    );
  }
}
