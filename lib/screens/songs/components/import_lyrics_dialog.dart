import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../../models/section.dart';
import '../../../models/song.dart';
import '../../../services/json/song_ai_prompt.dart';
import '../../../services/json/song_json_codec.dart';
import '../../../theme/mono_pulse_theme.dart';
import '../../../utils/chordpro.dart';
import '../../../utils/snackbar.dart';
import '../../../widgets/chord_chart_view.dart';
import '../../../widgets/custom_button.dart';

/// Result of the paste-import sheet: the sections plus any song-level metadata
/// recovered from a full ChordPro document (title/artist/key/tempo/time). The
/// caller applies the non-null fields to the song form.
class ImportedSong {
  ImportedSong({
    required this.sections,
    this.title,
    this.artist,
    this.ourKey,
    this.ourBpm,
    this.capo,
    this.timeTop,
    this.tags = const [],
    this.notes,
    this.leftOut = const [],
  });

  final List<Section> sections;
  final String? title;
  final String? artist;
  final String? ourKey;
  final int? ourBpm;
  final int? capo;
  final int? timeTop;
  final List<String> tags;
  final String? notes;

  /// What the pasted text holds that is not imported, in words for the user.
  final List<String> leftOut;

  ImportedSong withExtras(Iterable<String> tags, String? notes, int? capo) =>
      ImportedSong(
        sections: sections,
        title: title,
        artist: artist,
        ourKey: ourKey,
        ourBpm: ourBpm,
        capo: capo,
        timeTop: timeTop,
        tags: tags.toList(),
        notes: notes,
      );

  bool get hasMeta =>
      title != null ||
      artist != null ||
      ourKey != null ||
      ourBpm != null ||
      capo != null ||
      timeTop != null ||
      tags.isNotEmpty ||
      notes != null;
}

/// [added] on its own line under [notes], unless they hold it already.
String? joinNotes(String? notes, String? added) {
  if (added == null || (notes ?? '').contains(added)) return notes;
  return (notes ?? '').trim().isEmpty ? added : '$notes\n$added';
}

/// Bottom sheet to paste ChordPro / lyrics+chords and import it. A full ChordPro
/// document (with `{title}`/`{key}`/`{tempo}`/`{start_of_*}` directives) is parsed
/// by [chordProToSong] so title, artist, key, tempo, time signature AND the
/// sections all sync to the form; looser lyrics fall back to [parseSongSections]
/// for section-splitting only.
class ImportLyricsDialog extends StatefulWidget {
  const ImportLyricsDialog({super.key, this.seedTitle, this.seedArtist});

  /// Pre-typed title/artist from the caller's form — seeds the "Copy AI
  /// prompt" template (#73) so the user's AI is asked about the right song.
  final String? seedTitle;
  final String? seedArtist;

  @override
  State<ImportLyricsDialog> createState() => _ImportLyricsDialogState();
}

class _ImportLyricsDialogState extends State<ImportLyricsDialog> {
  final _controller = TextEditingController();
  static const _uuid = Uuid();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static final _blankBase = Song(
    id: '',
    title: '',
    artist: '',
    createdAt: DateTime(2000),
    updatedAt: DateTime(2000),
  );

  ImportedSong get _parsed {
    final text = _controller.text;

    // A pasted AI answer in Song JSON (#73). `{"` is never ChordPro, so such a
    // text is read as JSON or refused, not saved as lyrics.
    if (RegExp(r'\{\s*"').hasMatch(text)) return _fromJson(text);

    // A doc with directives → full ChordPro sync (metadata + structured sections).
    // ponytail: the `{` heuristic is enough; looser lyric pastes have none.
    if (text.contains('{')) {
      final p = chordProToSong(text, base: _blankBase);
      final sections = p.sections
          .map(
            (s) => Section(
              id: _uuid.v4(),
              name: s.name,
              notes: s.notes,
              chordChart: s.chordChart,
            ),
          )
          .toList();
      final hasTime = RegExp(
        r'\{\s*time\b',
        caseSensitive: false,
      ).hasMatch(text);
      return ImportedSong(
        sections: sections,
        title: p.song.title.isNotEmpty ? p.song.title : null,
        artist: p.song.artist.isNotEmpty ? p.song.artist : null,
        ourKey: p.song.ourKey,
        ourBpm: p.song.ourBPM,
        capo: p.song.capo,
        timeTop: hasTime ? p.song.accentBeats : null,
      );
    }

    // Loose lyrics with [Verse 1] / "Chorus:" headers — sections only.
    final sections = parseSongSections(text)
        .map((s) => Section(id: _uuid.v4(), name: s.name, chordChart: s.chart))
        .toList();
    return ImportedSong(sections: sections);
  }

  ImportedSong _fromJson(String text) {
    // AI chats like to wrap their answer in a ``` block.
    final json = text
        .replaceAll(RegExp(r'^\s*```\w*\s*$', multiLine: true), '')
        .trim();
    try {
      jsonDecode(json);
    } on FormatException {
      return ImportedSong(
        sections: const [],
        leftOut: const [
          'This JSON is broken or cut off. Copy the whole answer and paste it '
              'again.',
        ],
      );
    }
    final r = const SongJsonCodec().parse(json);
    if (r.successful.isEmpty) {
      return ImportedSong(sections: const [], leftOut: r.errors);
    }
    final s = r.successful.first;
    final more = r.successful.length - 1;
    final notes = s.notes?.trim() ?? '';
    return ImportedSong(
      sections: s.sections,
      title: s.title,
      artist: s.artist.isNotEmpty ? s.artist : null,
      ourKey: s.ourKey ?? s.originalKey,
      ourBpm: s.ourBPM ?? s.originalBPM,
      capo: s.capo,
      // The codec fills in 4 when the answer says nothing.
      timeTop: json.contains('"accentBeats"') ? s.accentBeats : null,
      tags: s.tags,
      notes: notes.isEmpty ? null : notes,
      leftOut: [
        if (more > 0)
          'Only the first song is imported here, $more more '
              '${more == 1 ? 'song is' : 'songs are'} not. Use Import on the '
              'song list to add all of them.',
        ...r.errors,
        ...r.warnings,
      ],
    );
  }

  void _import() => Navigator.pop(context, _parsed);

  Future<void> _copyAiPrompt() async {
    await Clipboard.setData(
      ClipboardData(
        text: songImportPrompt(
          title: widget.seedTitle,
          artist: widget.seedArtist,
        ),
      ),
    );
    if (!mounted) return;
    showAppSnackBar(
      context,
      'AI prompt copied — paste it to your AI, then paste its answer here',
    );
  }

  String _metaLine(ImportedSong p) => [
    if (p.title != null) '“${p.title}”',
    if (p.artist != null) p.artist!,
    if (p.ourKey != null) '${p.ourKey} · ${keyToScale(p.ourKey!).quality}',
    if (p.ourBpm != null) '${p.ourBpm} BPM',
    if (p.capo != null) 'Capo ${p.capo}',
    if (p.timeTop != null) '${p.timeTop}/4',
    if (p.tags.isNotEmpty) p.tags.join(', '),
    if (p.notes != null) 'notes: ${p.notes}',
  ].join('   ·   ');

  @override
  Widget build(BuildContext context) {
    final parsed = _parsed;
    final canImport = parsed.sections.isNotEmpty || parsed.hasMeta;
    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(
          left: MonoPulseSpacing.lg,
          right: MonoPulseSpacing.lg,
          bottom: MonoPulseSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Import lyrics & chords',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: MonoPulseSpacing.xs),
            Text(
              'Paste ChordPro. A full chart with {title}, {key}, {tempo} and '
              '{start_of_verse: …} blocks fills the whole song; plain lyrics with '
              '[Verse 1] or "Chorus:" just split into sections.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: MonoPulseSpacing.lg),
            TextField(
              controller: _controller,
              decoration: const InputDecoration(
                hintText:
                    '{title: Porch Light}\n{artist: The Glass Birds}\n{key: Dm}\n'
                    '{tempo: 123}\n\n{start_of_verse: Verse 1}\n[Dm]We left the '
                    'porch light [Gm]on\n{end_of_verse}',
                border: OutlineInputBorder(),
              ),
              maxLines: 12,
              minLines: 5,
              onChanged: (_) => setState(() {}),
            ),
            for (final message in parsed.leftOut) ...[
              const SizedBox(height: MonoPulseSpacing.sm),
              Text(
                message,
                style: MonoPulseTypography.bodyMedium.copyWith(
                  color: MonoPulseColors.warning,
                ),
              ),
            ],
            if (parsed.hasMeta) ...[
              const SizedBox(height: MonoPulseSpacing.lg),
              Text(
                'Song details detected:',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: MonoPulseSpacing.xs),
              Text(
                _metaLine(parsed),
                style: MonoPulseTypography.bodyMedium.copyWith(
                  color: MonoPulseColors.accentOrange,
                ),
              ),
            ],
            if (parsed.sections.isNotEmpty) ...[
              const SizedBox(height: MonoPulseSpacing.lg),
              Text(
                'Preview — ${parsed.sections.length} section(s):',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: MonoPulseSpacing.xs),
              Text(
                songMapSummary(parsed.sections.map((s) => s.name).toList()),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: MonoPulseSpacing.sm),
              for (final s in parsed.sections) ...[
                Text(
                  s.name,
                  style: MonoPulseTypography.titleMedium.copyWith(
                    color: MonoPulseColors.accentOrange,
                  ),
                ),
                const SizedBox(height: MonoPulseSpacing.xs),
                ChordChartView(chart: s.chordChart ?? ''),
                const SizedBox(height: MonoPulseSpacing.md),
              ],
            ],
            const SizedBox(height: MonoPulseSpacing.sm),
            // Wraps instead of overflowing on a narrow dialog: the prompt
            // button on the left, Cancel + Import on the right.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: MonoPulseSpacing.sm,
              children: [
                TextButton.icon(
                  onPressed: _copyAiPrompt,
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  label: const Text('Copy AI prompt'),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: MonoPulseSpacing.sm),
                    CustomButton(
                      onPressed: canImport ? _import : null,
                      label: parsed.sections.isEmpty
                          ? 'Import'
                          : 'Import ${parsed.sections.length}',
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
