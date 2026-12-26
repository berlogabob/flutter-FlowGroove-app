import 'package:material_ui/material_ui.dart';

import '../models/song.dart';
import '../theme/mono_pulse_theme.dart';
import 'stable_slot_text.dart';

/// A single setlist song row: a numbered avatar (or a custom [leading],
/// e.g. a drag handle), the song's title/artist, and — only when the song
/// actually resolves — [trailing] content such as key/BPM badges or action
/// icons.
///
/// When [song] is null the entry is an "unavailable song": a setlist item
/// whose songId doesn't resolve against the current song corpus. It still
/// renders a row (title "Unavailable song", no subtitle/trailing) instead of
/// being silently dropped from the list — an unresolvable entry is still an
/// entry. Shared by the read-only `SetlistViewScreen` and the editable
/// `CreateSetlistScreen` so both render orphaned entries identically.
class SetlistSongRow extends StatelessWidget {
  const SetlistSongRow({
    required this.index,
    required this.song,
    super.key,
    this.leading,
    this.trailing,
    this.onTap,
    this.performers,
    this.savedTitle,
    this.savedArtist,
    this.loadFailed = false,
    this.isCurrent = false,
  });

  final int index;
  final Song? song;
  final String? savedTitle;
  final String? savedArtist;
  final bool loadFailed;
  final Widget? leading;
  final Widget? trailing;

  /// Who plays this song, pre-formatted (see `performerLabel`). Null/empty
  /// hides the line entirely.
  final String? performers;

  /// Marks the currently selected song with a muted petrol fill and marker.
  final bool isCurrent;

  /// Tap handler; only wired when [song] resolves (an "Unavailable song" row
  /// stays inert, same guard as [trailing]).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final song = this.song;
    final performers = this.performers;
    final showPerformers =
        song != null && performers != null && performers.isNotEmpty;
    // The current row is pale mint in both themes: dark ink on it, and the
    // light palette for the caller's leading and trailing widgets.
    final ink = isCurrent ? MonoPulseColors.charcoal : null;
    Widget onFill(Widget child) => !isCurrent
        ? child
        : Theme(
            data: Theme.of(context)
                .copyWith(extensions: const [MonoPulsePalette.light]),
            child: IconTheme.merge(
              data: const IconThemeData(color: MonoPulseColors.charcoal),
              child: child,
            ),
          );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: song == null ? null : onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 72),
          padding: const EdgeInsets.only(
            top: MonoPulseSpacing.sm,
            bottom: MonoPulseSpacing.sm,
            right: MonoPulseSpacing.md,
          ),
          decoration: BoxDecoration(
            color: isCurrent ? MonoPulseColors.selection : null,
            border: Border(bottom: BorderSide(color: context.mp.borderSubtle)),
          ),
          child: Row(
            children: [
              if (isCurrent)
                Container(
                  width: 3,
                  height: 40,
                  color: MonoPulseColors.selectionInk,
                )
              else
                const SizedBox(width: 3),
              SizedBox(
                width: 44,
                child: Center(
                  child: leading != null
                      ? onFill(leading!)
                      : Text(
                          '${index + 1}',
                          style: MonoPulseTypography.bodyMedium.copyWith(
                            color: ink ?? context.mp.textTertiary,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                ),
              ),
              const SizedBox(width: MonoPulseSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      song?.title ??
                          (savedTitle?.trim().isNotEmpty == true
                              ? savedTitle!
                              : 'Unavailable song'),
                      style: TextStyle(
                        color: ink ?? context.mp.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (song == null) ...[
                      if (savedArtist?.trim().isNotEmpty == true)
                        Text(
                          savedArtist!,
                          style: MonoPulseTypography.bodyMedium.copyWith(
                            color: ink ?? context.mp.textSecondary,
                          ),
                        ),
                      Text(
                        loadFailed
                            ? 'Could not load songs. Try again later.'
                            : 'Deleted or no longer shared with you.',
                        style: MonoPulseTypography.bodyMedium.copyWith(
                          color: ink ?? context.mp.textSecondary,
                        ),
                      ),
                    ],
                    if (song != null) ...[
                      Text(
                        song.artist,
                        style: MonoPulseTypography.bodyMedium.copyWith(
                          color: ink ?? context.mp.textSecondary,
                        ),
                      ),
                      if (showPerformers)
                        Text(
                          performers,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MonoPulseTypography.bodySmall.copyWith(
                            color: ink ?? context.mp.textTertiary,
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              if (song != null && trailing != null) ...[
                const SizedBox(width: MonoPulseSpacing.sm),
                onFill(trailing!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// BPM column of a setlist row: fixed width for three digits, right-aligned,
/// kept when [bpm] is null, so Play and key line up in every row.
class SetlistBpmSlot extends StatelessWidget {
  const SetlistBpmSlot(this.bpm, {this.color, super.key});

  final int? bpm;
  final Color? color;

  static const width = 32.0;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: bpm == null
          ? null
          : Align(
              alignment: Alignment.centerRight,
              child: StableSlotText(
                '$bpm',
                sample: '000',
                alignment: Alignment.centerRight,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
    );
  }
}

class SetlistKeySlot extends StatelessWidget {
  const SetlistKeySlot(
    this.songKey, {
    required this.color,
    required this.background,
    super.key,
  });

  final String? songKey;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    alignment: Alignment.center,
    padding: const EdgeInsets.all(MonoPulseSpacing.xs),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(MonoPulseRadius.small),
    ),
    child: StableSlotText(
      songKey ?? '-',
      sample: 'B♭m',
      style: TextStyle(fontWeight: FontWeight.w700, color: color),
    ),
  );
}

/// Key and BPM of a setlist row as one control (UX audit P1-4). When the
/// setlist plays the song in its own key or tempo, a dot in front marks it;
/// the dot's slot is always there so rows never shift (S1, S5). With [onTap]
/// it opens the per-gig override sheet.
class SetlistKeyBpmSlots extends StatelessWidget {
  const SetlistKeyBpmSlots({
    required this.songKey,
    required this.bpm,
    required this.overridden,
    this.onTap,
    super.key,
  });

  final String? songKey;
  final int? bpm;

  /// This gig changes the song's key or BPM.
  final bool overridden;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final values = [
      'Key ${songKey ?? 'not set'}',
      'BPM ${bpm ?? 'not set'}',
      if (overridden) 'set for this gig',
    ].join(', ');
    return Semantics(
      button: onTap != null,
      label: values,
      hint: onTap == null ? null : 'Change key and BPM for this gig',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MonoPulseRadius.small),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: MonoPulseSpacing.sm,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: overridden
                        ? MonoPulseColors.info
                        : MonoPulseColors.transparent,
                  ),
                ),
              ),
              const SizedBox(width: MonoPulseSpacing.xs),
              SetlistKeySlot(
                songKey,
                color: MonoPulseColors.selectionInk,
                background: MonoPulseColors.selection,
              ),
              const SizedBox(width: MonoPulseSpacing.sm),
              SetlistBpmSlot(bpm, color: context.mp.textPrimary),
            ],
          ),
        ),
      ),
    );
  }
}
