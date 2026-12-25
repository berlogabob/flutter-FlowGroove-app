import 'package:material_ui/material_ui.dart';

import '../../models/song.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../widgets/custom_button.dart';
import '../songs/components/bpm_selector.dart';
import '../songs/models/song_form_data.dart';

/// What the sheet hands back: this gig's key and BPM for the song. A null
/// field means "play it as the song says".
typedef GigOverrideResult = ({String? key, int? bpm});

/// Per-gig key/BPM for one setlist song (UX audit P1-4). Opened from the key
/// or BPM slot of a setlist row. Returns null when dismissed.
///
/// The song itself is never changed: the values live on the setlist entry, so
/// the same song keeps its own key and tempo in every other setlist.
Future<GigOverrideResult?> showGigOverrideSheet({
  required BuildContext context,
  required Song song,
  String? keyOverride,
  int? bpmOverride,
}) {
  return showModalBottomSheet<GigOverrideResult>(
    context: context,
    isScrollControlled: true,
    builder: (context) => GigOverrideSheet(
      song: song,
      keyOverride: keyOverride,
      bpmOverride: bpmOverride,
    ),
  );
}

class GigOverrideSheet extends StatefulWidget {
  const GigOverrideSheet({
    required this.song,
    this.keyOverride,
    this.bpmOverride,
    super.key,
  });

  /// The song as stored (its own key and BPM).
  final Song song;
  final String? keyOverride;
  final int? bpmOverride;

  @override
  State<GigOverrideSheet> createState() => _GigOverrideSheetState();
}

class _GigOverrideSheetState extends State<GigOverrideSheet> {
  late String _base;
  late String _modifier;
  late final TextEditingController _bpm;

  @override
  void initState() {
    super.initState();
    // SongFormData parses a key string into the picker's root + modifier.
    final parsed = SongFormData.fromSong(
      widget.song.copyWith(ourKey: widget.keyOverride ?? widget.song.ourKey),
    );
    _base = parsed.ourKeyBase;
    _modifier = parsed.ourKeyModifier;
    _bpm = TextEditingController(
      text: (widget.bpmOverride ?? widget.song.ourBPM)?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _bpm.dispose();
    super.dispose();
  }

  String get _explanation {
    final key = widget.song.ourKey ?? '';
    final bpm = widget.song.ourBPM;
    final parts = [if (key.isNotEmpty) key, if (bpm != null) '$bpm BPM'];
    return parts.isEmpty
        ? '${widget.song.title} has no key or BPM of its own. Changes here '
              'are only for this gig.'
        : '${widget.song.title}: the song stays ${parts.join(' · ')}.';
  }

  void _save() {
    final key = '$_base$_modifier';
    final bpm = int.tryParse(_bpm.text.trim());
    // Only what differs from the song is an override.
    Navigator.pop<GigOverrideResult>(context, (
      key: key.isEmpty || key == (widget.song.ourKey ?? '') ? null : key,
      bpm: bpm == null || bpm <= 0 || bpm == widget.song.ourBPM ? null : bpm,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final hasOverride =
        widget.keyOverride != null || widget.bpmOverride != null;
    return Padding(
      padding: EdgeInsets.only(
        left: MonoPulseSpacing.lg,
        right: MonoPulseSpacing.lg,
        top: MonoPulseSpacing.lg,
        bottom: MediaQuery.of(context).viewInsets.bottom + MonoPulseSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Key & BPM for this gig',
            style: MonoPulseTypography.titleLarge,
          ),
          const SizedBox(height: MonoPulseSpacing.xs),
          Text(
            _explanation,
            style: MonoPulseTypography.bodySmall.copyWith(
              color: context.mp.textSecondary,
            ),
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          KeyBpmRow(
            label: 'This gig',
            base: _base,
            modifier: _modifier,
            bpmController: _bpm,
            onKeyChanged: (base, modifier) => setState(() {
              _base = base;
              _modifier = modifier;
            }),
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          Row(
            children: [
              // Always laid out (S1): disabled when there is nothing to reset.
              CustomButton(
                label: 'Use song values',
                variant: ButtonVariant.text,
                onPressed: hasOverride
                    ? () => Navigator.pop<GigOverrideResult>(context, (
                        key: null,
                        bpm: null,
                      ))
                    : null,
              ),
              const Spacer(),
              CustomButton(label: 'Save', onPressed: _save),
            ],
          ),
        ],
      ),
    );
  }
}
