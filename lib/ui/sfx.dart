import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/widgets.dart';

/// Sound effects. Playing is best-effort: if the platform can't play sound
/// (tests, a browser that blocks audio) nothing happens.
abstract final class Sfx {
  /// Off under the test binding (no audio plugin there); on in the app.
  static bool? enabled;
  static bool get _on => enabled ?? WidgetsBinding.instance is WidgetsFlutterBinding;

  /// Counts plays, so tests can check a sound was asked for.
  static int fanfarePlays = 0;

  static AudioPlayer? _player;

  /// The Wheel game's victory fanfare (assets/sfx/fanfare.wav, made by
  /// tool/sfx/make_fanfare.py).
  static Future<void> fanfare() async {
    fanfarePlays++;
    if (!_on) return;
    try {
      final p = _player ??= AudioPlayer();
      await p.stop();
      await p.play(AssetSource('sfx/fanfare.wav'), volume: 0.8);
    } catch (e) {
      debugPrint('Fanfare not played: $e');
    }
  }
}
