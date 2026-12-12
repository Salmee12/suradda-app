import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class KaraokeNotificationService {
  final _plugin = FlutterLocalNotificationsPlugin();
  static const _id = 42;

  Future<void> init() async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings();
    await _plugin.initialize(
      const InitializationSettings(android: android, iOS: ios),
    );
  }

  Future<void> show(String title, String body) async {
    const android = AndroidNotificationDetails(
      'karaoke',
      'Karaoke',
      channelDescription: 'Karaoke job status',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      onlyAlertOnce: true,
    );
    const details = NotificationDetails(
      android: android,
      iOS: DarwinNotificationDetails(),
    );
    await _plugin.show(_id, title, body, details);
  }

  Future<void> clear() => _plugin.cancel(_id);
}