// Keep registration-token APIs for the FCM HTTP v1 sender in the accompanying
// Edge Function. FID registration needs a coordinated server migration.
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/firebase/firebase_runtime.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessageBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  // Notification payloads are displayed by Android; do not display duplicates.
}

class PushNotificationService {
  PushNotificationService._();
  static final instance = PushNotificationService._();
  final _local = FlutterLocalNotificationsPlugin();
  bool _started = false;
  String? _token;
  String? _boundUser;
  Future<void> _pending = Future.value();
  void Function()? _onOpen;
  bool _pendingOpen = false;

  Future<void> start({required void Function() onOpen}) async {
    if (_started || !FirebaseRuntime.ready) return;
    _started = true;
    _onOpen = onOpen;
    try {
      await _local.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_notification'),
        ),
        onDidReceiveNotificationResponse: (response) {
          final data = response.payload;
          if (data != null) _open(Map<String, dynamic>.from(jsonDecode(data)));
        },
      );
      await _local
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(
            const AndroidNotificationChannel(
              'liverride_updates',
              'Notifikasi Liverride',
              importance: Importance.high,
            ),
          );
      FirebaseMessaging.onMessage.listen((message) async {
        if (!_forCurrentUser(message.data)) return;
        final notification = message.notification;
        if (notification == null) return;
        await _local.show(
          id:
              (message.messageId ?? '${notification.title}:${message.sentTime}')
                  .hashCode &
              0x7fffffff,
          title: notification.title,
          body: notification.body,
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              'liverride_updates',
              'Notifikasi Liverride',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
          payload: jsonEncode(message.data),
        );
      });
      FirebaseMessaging.onMessageOpenedApp.listen(
        (message) => _open(message.data),
      );
      FirebaseMessaging.instance.onTokenRefresh.listen(
        (token) => _queueSync(token),
      );
      Supabase.instance.client.auth.onAuthStateChange.listen(
        (_) => _queueSync(),
      );
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _open(initial.data);
      _queueSync();
    } catch (_) {
      debugPrint('Push notification setup not available.');
    }
  }

  bool _forCurrentUser(Map<String, dynamic> data) {
    final user = Supabase.instance.client.auth.currentUser?.id;
    return user != null && (data['user_id'] == null || data['user_id'] == user);
  }

  void _open(Map<String, dynamic> data) {
    if (!_forCurrentUser(data)) return;
    _pendingOpen = true;
    openPending();
  }

  void openPending() {
    if (!_pendingOpen || Supabase.instance.client.auth.currentUser == null) {
      return;
    }
    _pendingOpen = false;
    _onOpen?.call();
  }

  void _queueSync([String? token]) {
    _pending = _pending.then((_) => _sync(token)).catchError((Object _) {
      debugPrint(
        'Push token not registered; backend setup or connection needed.',
      );
    });
  }

  Future<void> _sync(String? refreshedToken) async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser?.id;
    if (user == null) {
      if (_boundUser != null) {
        await FirebaseMessaging.instance.deleteToken();
        await _local.cancelAll();
      }
      _boundUser = null;
      _token = null;
      return;
    }
    final permission = await FirebaseMessaging.instance.requestPermission();
    if (permission.authorizationStatus == AuthorizationStatus.denied) return;
    final token = refreshedToken ?? await FirebaseMessaging.instance.getToken();
    if (token == null || client.auth.currentUser?.id != user) return;
    await client.rpc('register_push_token', params: {'p_token': token});
    _token = token;
    _boundUser = user;
  }

  Future<void> unregister() async {
    if (!FirebaseRuntime.ready || !_started) return;
    await _pending;
    try {
      if (_token != null) {
        await Supabase.instance.client
            .from('push_tokens')
            .delete()
            .eq('token', _token!);
      }
    } catch (_) {
      debugPrint('Old push token could not be removed from backend.');
    }
    // Revoke at FCM too, even when the backend is offline.
    await FirebaseMessaging.instance.deleteToken();
    await _local.cancelAll();
    _token = null;
    _boundUser = null;
    _pendingOpen = false;
  }
}
