import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../services/server_config_service.dart';

/// AdMob ad unit IDs (StreamMax Android app).
class AdIds {
  static const String nativeHome = 'ca-app-pub-9248835307778817/3914961054';
  static const String bannerHome = 'ca-app-pub-9248835307778817/8520741274';
}

/// Native advanced ad shown between home-screen movie rows.
/// Collapses to nothing until (and unless) an ad actually loads.
class NativeAdWidget extends StatefulWidget {
  const NativeAdWidget({super.key});

  @override
  State<NativeAdWidget> createState() => _NativeAdWidgetState();
}

class _NativeAdWidgetState extends State<NativeAdWidget> {
  NativeAd? _ad;
  bool _loaded = false;
  int _retries = 0;
  Timer? _retryTimer;

  @override
  void initState() {
    super.initState();
    _loadWhenConfigSettled();
  }

  // Finding 226: defaults have ads ON; loading before the backend
  // config lands could show an ad after Abdul switched ads OFF.
  Future<void> _loadWhenConfigSettled() async {
    if (!ServerConfigService.settled.value) {
      await ServerConfigService.ensureLoaded()
          .timeout(const Duration(seconds: 10), onTimeout: () {});
    }
    if (mounted) _load();
  }

  void _load() {
    final ads = ServerConfigService.current.ads;
    if (!ads.nativeOn) return;
    _ad = NativeAd(
      adUnitId: ads.unitId('native', AdIds.nativeHome),
      request: const AdRequest(),
      nativeTemplateStyle: NativeTemplateStyle(
        templateType: TemplateType.medium,
        mainBackgroundColor: const Color(0xFF131720),
        cornerRadius: 14,
        callToActionTextStyle: NativeTemplateTextStyle(
          textColor: Colors.white,
          backgroundColor: const Color(0xFFE50914),
          style: NativeTemplateFontStyle.bold,
          size: 14,
        ),
        primaryTextStyle: NativeTemplateTextStyle(
          textColor: Colors.white,
          style: NativeTemplateFontStyle.bold,
          size: 15,
        ),
        secondaryTextStyle: NativeTemplateTextStyle(
          textColor: const Color(0xFF9EA3AE),
          size: 12,
        ),
        tertiaryTextStyle: NativeTemplateTextStyle(
          textColor: const Color(0xFF9EA3AE),
          size: 12,
        ),
      ),
      listener: NativeAdListener(
        onAdLoaded: (_) {
          if (mounted) setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('[Ads] Native failed: $error');
          ad.dispose();
          _ad = null;
          if (mounted && _retries < 3) {
            _retries++;
            _retryTimer =
                Timer(const Duration(seconds: 30), () {
              if (mounted) _load();
            });
          }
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
    if (!_loaded ||
        _ad == null ||
        !ServerConfigService.current.ads.nativeOn) {
      return const SizedBox.shrink();
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      height: 320,
      decoration: BoxDecoration(
        color: const Color(0xFF131720),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF202634)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: AdWidget(ad: _ad!),
      ),
    );
  }
}

/// Anchored banner ad. Collapses until an ad loads.
class BannerAdWidget extends StatefulWidget {
  const BannerAdWidget({super.key});

  @override
  State<BannerAdWidget> createState() => _BannerAdWidgetState();
}

class _BannerAdWidgetState extends State<BannerAdWidget> {
  BannerAd? _ad;
  bool _loaded = false;
  int _retries = 0;
  Timer? _retryTimer;

  @override
  void initState() {
    super.initState();
    _loadWhenConfigSettled();
  }

  Future<void> _loadWhenConfigSettled() async {
    if (!ServerConfigService.settled.value) {
      await ServerConfigService.ensureLoaded()
          .timeout(const Duration(seconds: 10), onTimeout: () {});
    }
    if (mounted) _load();
  }

  void _load() {
    final ads = ServerConfigService.current.ads;
    if (!ads.bannerOn) return;
    _ad = BannerAd(
      adUnitId: ads.unitId('banner', AdIds.bannerHome),
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) {
          if (mounted) setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('[Ads] Banner failed: $error');
          ad.dispose();
          _ad = null;
          if (mounted && _retries < 3) {
            _retries++;
            _retryTimer =
                Timer(const Duration(seconds: 30), () {
              if (mounted) _load();
            });
          }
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
    if (!_loaded ||
        _ad == null ||
        !ServerConfigService.current.ads.bannerOn) {
      return const SizedBox.shrink();
    }
    return Container(
      alignment: Alignment.center,
      margin: const EdgeInsets.only(bottom: 10),
      width: _ad!.size.width.toDouble(),
      height: _ad!.size.height.toDouble(),
      child: AdWidget(ad: _ad!),
    );
  }
}
