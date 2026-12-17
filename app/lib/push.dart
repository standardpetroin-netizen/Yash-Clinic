// Firebase Cloud Messaging is the only notification channel: it is free, it
// reaches the phone with the app closed, and it needs no per-message billing.
// The phone learns its Firebase config from the clinic server, so there is no
// google-services.json to hunt for: paste the values in Ops centre -> Messages.
import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'core.dart';

/// Background handler has to be a top-level function with this pragma.
@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  // The system tray shows the notification payload by itself; nothing to do here.
}

class PushService {
  static bool ready = false;
  static String? token;
  static String? error;
  static final _messages = StreamController<RemoteMessage>.broadcast();
  static Stream<RemoteMessage> get onMessage => _messages.stream;

  /// Called once after the session is known. Safe to call again.
  static Future<void> start() async {
    if (ready || kIsWeb) return; // the web build uses the browser's own push
    try {
      final cfg = Map<String, dynamic>.from(await Api.get('/api/public/firebase-config'));
      if (cfg['configured'] != true) {
        error = 'Firebase config not set on the server yet';
        return;
      }
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: FirebaseOptions(
            apiKey: '${cfg['apiKey']}',
            appId: '${cfg['appId']}',
            messagingSenderId: '${cfg['messagingSenderId']}',
            projectId: '${cfg['projectId']}',
            storageBucket: '${cfg['storageBucket'] ?? ''}',
          ),
        );
      }
      FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
      final settings = await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        error = 'Notifications are blocked in the phone settings';
        return;
      }
      token = await FirebaseMessaging.instance.getToken();
      if (token != null) {
        try { await Api.post('/api/push/register', {'token': token, 'platform': defaultTargetPlatform.name}); } catch (_) {}
      }
      FirebaseMessaging.instance.onTokenRefresh.listen((t) async {
        token = t;
        try { await Api.post('/api/push/register', {'token': t, 'platform': defaultTargetPlatform.name}); } catch (_) {}
      });
      FirebaseMessaging.onMessage.listen(_messages.add);
      ready = true;
      error = null;
    } catch (e) {
      error = '$e';
      ready = false;
    }
  }

  /// Staff can stop alarms on this phone without logging out.
  static Future<void> stop() async {
    try {
      if (token != null) await Api.post('/api/push/unregister', {'token': token});
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
    token = null;
    ready = false;
  }
}
