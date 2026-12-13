import 'package:flutter/material.dart';

/// Animated FocusFin splash, shown while the app signs in and opens the
/// database. It is the very first thing Flutter draws, so it must stay
/// light: no providers, no plugins, no async work.
class FocusFinSplash extends StatefulWidget {
  const FocusFinSplash({super.key});

  @override
  State<FocusFinSplash> createState() => _FocusFinSplashState();
}

class _FocusFinSplashState extends State<FocusFinSplash>
    with SingleTickerProviderStateMixin {
  static const _word = 'FocusFin';

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..forward();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Same colours as the native splash, so the hand-over is seamless.
    final bg = dark ? const Color(0xFF0E0E0F) : const Color(0xFFF4F3EF);
    final text = dark ? const Color(0xFFF0EEE9) : const Color(0xFF111111);
    const accent = Color(0xFF34D399); // AppColors.emerald

    return Scaffold(
      backgroundColor: bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Each letter rises and fades in, one after another.
            Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(_word.length, (i) {
                final start = i / (_word.length + 2);
                final anim = CurvedAnimation(
                  parent: _controller,
                  curve: Interval(start, (start + 0.35).clamp(0.0, 1.0),
                      curve: Curves.easeOutCubic),
                );
                return AnimatedBuilder(
                  animation: anim,
                  builder: (_, child) => Opacity(
                    opacity: anim.value,
                    child: Transform.translate(
                      offset: Offset(0, 14 * (1 - anim.value)),
                      child: child,
                    ),
                  ),
                  child: Text(
                    _word[i],
                    style: TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                      // "Fin" in the accent colour.
                      color: i >= 5 ? accent : text,
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: 140,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  minHeight: 4,
                  color: accent,
                  backgroundColor: text.withOpacity(0.1),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
