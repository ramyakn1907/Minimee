import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class SmsReaderService {
  static const MethodChannel _methodChannel = MethodChannel('com.example.money_assistant/sms');
  static const EventChannel _eventChannel = EventChannel('com.example.money_assistant/sms_incoming');

  bool get isAndroidDevice => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> hasSmsPermission() async {
    if (!isAndroidDevice) return false;
    try {
      final granted = await _methodChannel.invokeMethod<bool>('hasSmsPermission');
      return granted == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestSmsPermission() async {
    if (!isAndroidDevice) return false;
    try {
      final granted = await _methodChannel.invokeMethod<bool>('requestSmsPermission');
      return granted == true;
    } catch (_) {
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> readInboxSms({
    int lookbackDays = 14,
    int maxResults = 100,
    int sinceMillis = 0,
  }) async {
    if (!isAndroidDevice) return [];
    final raw = await _methodChannel.invokeMethod<List<dynamic>>(
      'readInboxSms',
      {'lookbackDays': lookbackDays, 'maxResults': maxResults, 'sinceMillis': sinceMillis},
    );
    if (raw == null) return [];
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Stream<Map<String, dynamic>> incomingSmsStream() {
    if (!isAndroidDevice) return const Stream.empty();
    return _eventChannel
        .receiveBroadcastStream()
        .map((event) => Map<String, dynamic>.from(event as Map));
  }
}
