import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/mono_pulse_theme.dart';
import 'app_card.dart';

/// One first-run tip: an icon and a sentence, remembered once dismissed.
class FirstRunTip {
  const FirstRunTip({required this.id, required this.icon, required this.text});

  /// Stable key: the tip is stored as seen under `first_run_hint.<id>`.
  final String id;
  final IconData icon;
  final String text;
}

/// Tips for features with no visible affordance (UX audit P3-10).
abstract final class FirstRunTips {
  static const menu = FirstRunTip(
    id: 'menu',
    icon: Icons.more_horiz,
    text:
        'Tap More for your tools, profile, settings and Help. Inside a screen '
        'it becomes Menu; a dot on it means that screen has its own actions.',
  );
  static const songGestures = FirstRunTip(
    id: 'song_gestures',
    icon: Icons.swipe_left_outlined,
    text:
        'Swipe a song left to delete it. In Manual order, hold a song and '
        'drag it to move it.',
  );
  static const quickAction = FirstRunTip(
    id: 'quick_action',
    icon: Icons.push_pin_outlined,
    text:
        'The pinned button on each card runs its quick action. Choose what '
        'it does in Settings.',
  );

  static const home = [menu];
  static const songs = [songGestures, quickAction];
}

/// Shows the first tip in [tips] the user has not dismissed yet, one at a
/// time, and nothing once all are seen. A tip stays hidden until the stored
/// state is read, so a returning user never sees it flash.
class FirstRunHint extends StatefulWidget {
  const FirstRunHint({
    required this.tips,
    super.key,
    this.padding = const EdgeInsets.only(top: MonoPulseSpacing.md),
  });

  final List<FirstRunTip> tips;

  /// Space around the card; the default suits a column that is already
  /// inset from the screen edges.
  final EdgeInsetsGeometry padding;

  static String storageKey(FirstRunTip tip) => 'first_run_hint.${tip.id}';

  @override
  State<FirstRunHint> createState() => _FirstRunHintState();
}

class _FirstRunHintState extends State<FirstRunHint> {
  SharedPreferences? _prefs;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) setState(() => _prefs = prefs);
    }, onError: (Object _) {});
  }

  FirstRunTip? get _current {
    final prefs = _prefs;
    if (prefs == null) return null;
    for (final tip in widget.tips) {
      if (prefs.getBool(FirstRunHint.storageKey(tip)) != true) return tip;
    }
    return null;
  }

  void _dismiss(FirstRunTip tip) {
    _prefs?.setBool(FirstRunHint.storageKey(tip), true);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final tip = _current;
    if (tip == null) return const SizedBox.shrink();
    return Padding(
      padding: widget.padding,
      child: AppCard(
        padding: const EdgeInsets.only(left: MonoPulseSpacing.lg),
        child: Row(
          children: [
            Icon(tip.icon, color: MonoPulseColors.accentOrange),
            const SizedBox(width: MonoPulseSpacing.md),
            Expanded(
              child: Text(
                tip.text,
                style: MonoPulseTypography.bodySmall.copyWith(
                  color: context.mp.textSecondary,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Got it',
              icon: Icon(Icons.close, color: context.mp.textSecondary),
              onPressed: () => _dismiss(tip),
            ),
          ],
        ),
      ),
    );
  }
}
