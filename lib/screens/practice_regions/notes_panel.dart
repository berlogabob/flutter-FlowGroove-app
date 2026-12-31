part of '../practice_regions_screen.dart';

extension _RecordingNotes on _PracticeRegionsScreenState {
  List<AudioMarker> get _markers => entryNotes(_entry);

  int get _notePositionMs => _sync && _entry.grid != null
      ? _syncGrid.msOfBar(ref.read(backingTransportProvider).songBar)
      : _positionMs;

  Future<void> _seekNote(int ms) async {
    if (_sync) await _setSync(false);
    if (mounted) await _seekTimeline(ms);
  }

  Future<void> _saveTitle() async {
    if (!_canEdit || _busy) return;
    final text = _title.text.trim();
    if (text == (_entry.title ?? '')) return;
    await _save(_entry.copyWith(title: text));
  }

  Future<void> _addMarkerAtPlayhead() async {
    if (!_canEdit || _busy) return;
    final controller = TextEditingController();
    final at = _notePositionMs;
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.mp.surface,
        title: Text(
          'Note at ${formatTimestamp(at, padMinutes: false)}',
          style: TextStyle(color: dialogContext.mp.textPrimary),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'e.g. good chorus entry',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.pop(dialogContext, v),
        ).namedByHint,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    // Not disposed: the dialog still animates out with this controller; it
    // holds no listeners, so GC takes it.
    if (!mounted || !_canEdit || _busy || text == null || text.trim().isEmpty) {
      return;
    }
    await _save(
      _entry.copyWith(
        notes: upsertMarker(_markers, (ms: at, text: text.trim())),
        body: bodyWithoutMarkers(_entry.body),
      ),
    );
  }

  Future<void> _deleteMarker(AudioMarker marker) async {
    if (!_canEdit || _busy) return;
    final kept = [..._markers]..removeWhere((m) => m.ms == marker.ms);
    await _save(
      _entry.copyWith(notes: kept, body: bodyWithoutMarkers(_entry.body)),
    );
  }

  Widget _editableTitle() {
    const key = ValueKey('recording-title');
    final style = MonoPulseTypography.titleLarge.copyWith(
      color: context.mp.textPrimary,
    );
    if (!_editingTitle) {
      return InkWell(
        key: key,
        onTap: () => _update(() => _editingTitle = true),
        child: SizedBox(
          width: double.infinity,
          child: Text(
            _title.text.isEmpty ? 'Practice regions' : _title.text,
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    return TextField(
      key: key,
      autofocus: true,
      controller: _title,
      focusNode: _titleFocus,
      style: style,
      decoration: const InputDecoration(
        hintText: 'Practice regions',
        border: InputBorder.none,
        filled: false,
        contentPadding: EdgeInsets.zero,
      ),
      onSubmitted: (_) => _saveTitle(),
      onTapOutside: (_) => _titleFocus.unfocus(),
    ).namedByHint;
  }

  Widget _collapsedNotes(int count) => ListTile(
    key: const ValueKey('recording-notes'),
    minTileHeight: MonoPulseSpacing.massive,
    title: Text('Notes · $count', style: MonoPulseTypography.titleMedium),
    trailing: const Icon(Icons.expand_more),
    onTap: () => _update(() => _notesExpanded = true),
  );

  Widget _emptyNotes(int positionMs, {required bool canEdit}) => Padding(
    key: const ValueKey('recording-notes'),
    padding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.lg),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Text('Notes', style: MonoPulseTypography.titleMedium),
        if (canEdit)
          Tooltip(
            message:
                'No notes yet. Play the take and drop one where something '
                'happens — tap it later to jump straight back.',
            child: TextButton.icon(
              onPressed: _addMarkerAtPlayhead,
              icon: const Icon(Icons.add, size: 18),
              label: _NoteTimeLabel(
                positionMs: positionMs,
                durationMs: _durationMs,
              ),
            ),
          ),
      ],
    ),
  );
}

class _NotesPanel extends StatelessWidget {
  const _NotesPanel({
    required this.markers,
    required this.positionMs,
    required this.durationMs,
    required this.onSeek,
    this.onAdd,
    this.onDelete,
  });

  final List<AudioMarker> markers;
  final int positionMs;
  final int durationMs;
  final Future<void> Function(int) onSeek;
  final VoidCallback? onAdd;
  final void Function(AudioMarker)? onDelete;

  @override
  Widget build(BuildContext context) {
    final active = activeMarkerIndex(markers, positionMs);
    return ListView(
      key: const ValueKey('recording-notes'),
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.lg),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Notes', style: MonoPulseTypography.titleMedium),
            if (onAdd != null)
              TextButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add, size: 18),
                label: _NoteTimeLabel(
                  positionMs: positionMs,
                  durationMs: durationMs,
                ),
              ),
          ],
        ),
        if (markers.isEmpty)
          Text(
            'No notes yet. Play the take and drop one where something '
            'happens — tap it later to jump straight back.',
            style: MonoPulseTypography.bodySmall.copyWith(
              color: context.mp.textSecondary,
            ),
          )
        else
          for (var i = 0; i < markers.length; i++)
            _MarkerRow(
              marker: markers[i],
              active: i == active,
              onTap: () => onSeek(markers[i].ms),
              onDelete: onDelete == null ? null : () => onDelete!(markers[i]),
            ),
      ],
    );
  }
}

class _NoteTimeLabel extends StatelessWidget {
  const _NoteTimeLabel({required this.positionMs, required this.durationMs});

  final int positionMs;
  final int durationMs;

  @override
  Widget build(BuildContext context) => StableSlotText(
    'at ${formatTimestamp(positionMs, padMinutes: false)}',
    sample: 'at ${formatTimestamp(durationMs, padMinutes: false)}',
    alignment: Alignment.centerLeft,
    style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
  );
}

/// Notes stay in file time; region boundaries and zoom never move them.
class _NoteTicksPainter extends CustomPainter {
  const _NoteTicksPainter({
    required this.markers,
    required this.viewStart,
    required this.viewEnd,
  });

  final List<AudioMarker> markers;
  final int viewStart;
  final int viewEnd;

  @override
  void paint(Canvas canvas, Size size) {
    final span = viewEnd - viewStart;
    if (span <= 0) return;
    final paint = Paint()
      ..color = MonoPulseColors.accentOrange
      ..strokeWidth = 2;
    for (final marker in markers) {
      if (marker.ms < viewStart || marker.ms > viewEnd) continue;
      final dx = (marker.ms - viewStart) / span * size.width;
      canvas.drawLine(Offset(dx, 2), Offset(dx, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_NoteTicksPainter oldDelegate) =>
      markers != oldDelegate.markers ||
      viewStart != oldDelegate.viewStart ||
      viewEnd != oldDelegate.viewEnd;
}

/// One timestamped comment; highlights while the playhead is inside it.
class _MarkerRow extends StatelessWidget {
  const _MarkerRow({
    required this.marker,
    required this.active,
    required this.onTap,
    required this.onDelete,
  });

  final AudioMarker marker;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      onTap: onTap,
      leading: Text(
        formatTimestamp(marker.ms, padMinutes: false),
        style: MonoPulseTypography.bodySmall.copyWith(
          color: active
              ? MonoPulseColors.accentOrange
              : context.mp.textSecondary,
          fontWeight: MonoPulseTypography.bold,
        ),
      ),
      title: Text(
        marker.text,
        style: TextStyle(
          color: active ? MonoPulseColors.accentOrange : context.mp.textPrimary,
        ),
      ),
      trailing: onDelete == null
          ? null
          : IconButton(
              tooltip: 'Delete note',
              icon: const Icon(Icons.close, size: 18),
              onPressed: onDelete,
            ),
    );
  }
}
