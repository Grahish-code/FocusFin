import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Asks for what SMS capture needs to never miss a message:
///  1. SMS permission (READ_SMS + RECEIVE_SMS) for the SMS receiver and the
///     inbox catch-up scan,
///  2. no battery optimisation, so Android doesn't freeze the listeners,
///  3. auto-start on phones that have that setting (Xiaomi, Realme/Oppo,
///     Vivo, Huawei…), asked once.
class CapturePermissions {
  static const _settings = MethodChannel('com.focusfin/settings');
  static const _keyAutoStartAsked = 'autostart_prompt_shown';
  static bool _checkedThisLaunch = false;

  /// For users who finished setup before these permissions existed. Runs at
  /// most once per app launch.
  static void checkOncePerLaunch(BuildContext context) {
    if (_checkedThisLaunch) return;
    _checkedThisLaunch = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) ensure(context);
    });
  }

  static Future<void> ensure(BuildContext context) async {
    try {
      if (!await Permission.sms.isGranted &&
          !await Permission.sms.isPermanentlyDenied) {
        await Permission.sms.request();
      }
      if (!await Permission.ignoreBatteryOptimizations.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_keyAutoStartAsked) ?? false) return;
      final hasAutoStart =
          await _settings.invokeMethod<bool>('hasAutoStartSettings') ?? false;
      if (!hasAutoStart || !context.mounted) return;
      await prefs.setBool(_keyAutoStartAsked, true);
      final open = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Allow auto-start'),
          content: const Text(
            'Your phone stops apps in the background. Turn on Auto-start '
            '(or "Allow background activity") for FocusFin so bank SMS are '
            'caught even when the app is closed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Later'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Open settings'),
            ),
          ],
        ),
      );
      if (open == true) await _settings.invokeMethod('openAutoStartSettings');
    } catch (e) {
      debugPrint('⚠️ [CapturePermissions] $e');
    }
  }
}
