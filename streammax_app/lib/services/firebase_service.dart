import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'update_service.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
    debugPrint('[FCM] Background push notification received: ${message.messageId}');
  } catch (e) {
    debugPrint('[FCM] Background message error: $e');
  }
}

class FirebaseService {
  static final FirebaseService _instance = FirebaseService._internal();
  factory FirebaseService() => _instance;
  FirebaseService._internal();

  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;

  FirebaseMessaging? _messaging;
  String? _fcmToken;
  String? get fcmToken => _fcmToken;

  FirebaseAnalytics? _analytics;
  FirebaseAnalytics? get analytics => _analytics;

  /// Set by main(): receives notification data on tap so the app can
  /// open the title instead of always landing on Home.
  void Function(Map<String, dynamic> data)? onNotificationTap;

  /// Flips true when Analytics is ready, so the app can attach the
  /// observer even if Firebase init outlived the launch timeout.
  final ValueNotifier<bool> analyticsReady = ValueNotifier<bool>(false);

  /// Must be called before runApp so background messages are handled
  /// even when the app was killed.
  static void registerBackgroundHandler() {
    FirebaseMessaging.onBackgroundMessage(
        _firebaseMessagingBackgroundHandler);
  }

  Future<void> init() async {
    try {
      // 1. Initialize Firebase Core
      await Firebase.initializeApp();
      _isInitialized = true;
      debugPrint('[FirebaseService] Firebase initialized successfully');

      // 2. Setup Firebase Analytics immediately (must complete before runApp attaches observer)
      await _setupAnalytics();

      // 3. Setup Cloud Messaging (FCM) in background so notification prompt / topic subscribe never stalls launch
      unawaited(_setupMessaging());
    } catch (e) {
      debugPrint('[FirebaseService] Initialization notice: $e');
      // Non-blocking: App proceeds even if Firebase is unavailable offline
    }
  }

  Future<void> _setupAnalytics() async {
    try {
      _analytics = FirebaseAnalytics.instance;
      analyticsReady.value = true;
      await _analytics?.setAnalyticsCollectionEnabled(true);

      // Finding 120: NO persistent analytics user ID. The old
      // install-timestamp ID (no randomness, so it also leaked
      // install time and could collide) tied screen, title,
      // search and download events to one device forever, while
      // the in-app Privacy Policy said data stays on the phone.
      // Clear any ID an older build stored/bound.
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('sm_analytics_user_id');
      } catch (_) {}
      await _analytics?.setUserId(id: null);

      // Set global User Properties
      await _analytics?.setUserProperty(
        name: 'app_version',
        value: UpdateService.currentVersion,
      );
      await _analytics?.setUserProperty(
        name: 'version_code',
        value: UpdateService.currentVersionCode.toString(),
      );
      await _analytics?.setUserProperty(name: 'install_source', value: 'website_apk');

      // Default event parameters: app version only, no user ID.
      await _analytics?.setDefaultEventParameters({
        'app_version': UpdateService.currentVersion,
        'version_code': UpdateService.currentVersionCode,
      });

      await _analytics?.logAppOpen();

      debugPrint('[Analytics] Firebase Analytics active (anonymous, no user ID)');
    } catch (e) {
      debugPrint('[Analytics] Setup notice: $e');
    }
  }

  Future<void> logScreenView(String screenName) async {
    try {
      await _analytics?.logScreenView(screenName: screenName);
    } catch (_) {}
  }

  // Finding 120: title-level and raw-search events are NOT
  // sent. Signatures keep title/id/term parameters so call
  // sites are unchanged, but only anonymous aggregate facts
  // (category, server label, query length) leave the phone.
  Future<void> logMovieView({required String title, required String id, String? category}) async {
    try {
      await _analytics?.logEvent(
        name: 'movie_view',
        parameters: {
          'category': category ?? 'general',
        },
      );
    } catch (_) {}
  }

  Future<void> logStreamStart({required String title, required String server}) async {
    try {
      await _analytics?.logEvent(
        name: 'stream_start',
        parameters: {
          'server_name': server,
        },
      );
    } catch (_) {}
  }

  Future<void> logSearch(String searchTerm) async {
    try {
      // Length only: debounced partial queries must never leave
      // the phone as raw search text.
      await _analytics?.logEvent(
        name: 'search',
        parameters: {
          'term_length': searchTerm.trim().length,
        },
      );
    } catch (_) {}
  }

  Future<void> logDownloadStart({required String title, required String id}) async {
    try {
      await _analytics?.logEvent(name: 'download_start');
    } catch (_) {}
  }

  Future<void> logEvent(String name, {Map<String, Object>? parameters}) async {
    try {
      await _analytics?.logEvent(name: name, parameters: parameters);
    } catch (_) {}
  }

  Future<void> _setupMessaging() async {
    try {
      _messaging = FirebaseMessaging.instance;

      // Background handler is registered in main() before runApp.

      // Request notification permission (Android 13+ & iOS)
      final settings = await _messaging?.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      debugPrint('[FCM] Permission granted: ${settings?.authorizationStatus}');

      // Subscribe to global topics for instant broadcast updates
      await _messaging?.subscribeToTopic('all_users');
      await _messaging?.subscribeToTopic('updates');
      await _messaging?.subscribeToTopic('new_movies');

      // Handle notifications when the app is in foreground.
      // FCM does not show a tray notification while the app is open,
      // so post one natively through MainActivity.
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        debugPrint('[FCM] Foreground notification received: ${message.notification?.title}');
        final title = message.notification?.title ??
            message.data['title'] as String? ??
            'StreamMax';
        final body = message.notification?.body ??
            message.data['body'] as String? ??
            '';
        const MethodChannel('com.waiz.streammax/push')
            .invokeMethod('show', {'title': title, 'body': body})
            .catchError((_) => null);
      });

      // Handle user tapping on notification to open app
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        debugPrint('[FCM] Notification opened: ${message.data}');
        onNotificationTap?.call(message.data);
      });
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) onNotificationTap?.call(initial.data);

      // Get device registration token
      // ignore: deprecated_member_use
      _fcmToken = await _messaging?.getToken();
      debugPrint('[FCM] Registered Device Token: $_fcmToken');
      _messaging?.onTokenRefresh.listen((token) {
        _fcmToken = token;
        debugPrint('[FCM] Token refreshed');
      });
    } catch (e) {
      debugPrint('[FCM] Messaging setup notice: $e');
    }
  }
}
