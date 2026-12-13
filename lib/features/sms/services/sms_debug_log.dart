import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// One line in Profile > SMS Activity.
class SmsLogEntry {
  final DateTime time;
  final String message;

  /// 'phone' when the Android listener wrote it, 'app' when Dart did.
  final String source;

  const SmsLogEntry(this.time, this.message, this.source);
}

/// A small on-device log of what happened to each bank SMS: shown,
/// skipped (and why), saved. Keeps the last [_max] lines per side and never
/// stores the SMS text itself.
class SmsDebugLog {
  SmsDebugLog._();

  static const _appKey = 'sms_debug_log'; // written here
  static const _phoneKey = 'sms_debug_native'; // written by Kotlin (NativeSmsLog.kt)
  static const _max = 60;

  static Future<void> add(String message) async {
    print('🧾 [SmsLog] $message');
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _decode(prefs.getString(_appKey));
      list.add({'t': DateTime.now().millisecondsSinceEpoch, 'm': message});
      final trimmed = list.length > _max ? list.sublist(list.length - _max) : list;
      await prefs.setString(_appKey, jsonEncode(trimmed));
    } catch (e) {
      print('🧾 [SmsLog] ⚠️ could not write log: $e');
    }
  }

  /// Both logs merged, newest first.
  static Future<List<SmsLogEntry>> readAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload(); // pick up lines Kotlin wrote while the app was open
    final out = <SmsLogEntry>[];
    void collect(String key, String source) {
      for (final m in _decode(prefs.getString(key))) {
        final t = (m['t'] as num?)?.toInt();
        final msg = m['m'] as String?;
        if (t == null || msg == null) continue;
        out.add(SmsLogEntry(DateTime.fromMillisecondsSinceEpoch(t), msg, source));
      }
    }

    collect(_appKey, 'app');
    collect(_phoneKey, 'phone');
    out.sort((a, b) => b.time.compareTo(a.time));
    return out;
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_appKey);
    await prefs.remove(_phoneKey);
  }

  static List<Map<String, dynamic>> _decode(String? json) {
    if (json == null || json.isEmpty) return [];
    try {
      return (jsonDecode(json) as List)
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
