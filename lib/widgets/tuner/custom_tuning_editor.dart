import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../models/instrument.dart';
import '../../models/tuner_preset.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/permissions_provider.dart';
import '../../providers/tuner_provider.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/snackbar.dart';
import '../app_dropdown_field.dart';
import '../../widgets/field_label.dart';
import '../custom_button.dart';

/// Custom Tuning Editor - Bottom sheet for creating custom tunings.
///
/// Visual interface: One row per string with a note selector.
/// User picks note name + octave for each string.
/// Saves to in-memory custom tunings list.
class CustomTuningEditor extends ConsumerStatefulWidget {
  const CustomTuningEditor({super.key, this.bandId, this.songId});

  final String? bandId;
  final String? songId;

  @override
  ConsumerState<CustomTuningEditor> createState() => _CustomTuningEditorState();
}

class _CustomTuningEditorState extends ConsumerState<CustomTuningEditor> {
  final _nameController = TextEditingController();
  String? _nameError;
  late List<String> _selectedNotes;
  late int _stringCount;
  late List<String> _stringLabels;
  TunerPresetScope _scope = TunerPresetScope.local;
  bool _isSaving = false;

  // Available note names for picker
  static const _noteNames = [
    'C',
    'C#',
    'D',
    'D#',
    'E',
    'F',
    'F#',
    'G',
    'G#',
    'A',
    'A#',
    'B',
  ];

  // Available octaves
  static const _octaves = [0, 1, 2, 3, 4, 5, 6, 7, 8];

  @override
  void initState() {
    super.initState();
    _initFromState();
  }

  void _initFromState() {
    final state = ref.read(tunerProvider);
    final instrument = state.selectedInstrument;

    _stringCount = instrument?.stringCount ?? 6;
    if (_stringCount == 0) _stringCount = 1;
    _stringLabels =
        instrument?.stringLabels ??
        List.generate(_stringCount, (i) => '${i + 1}');

    // Initialize with the current tuning's notes or defaults
    final currentTuning = state.selectedTuning;
    _selectedNotes = currentTuning != null && currentTuning.notes.isNotEmpty
        ? List.from(currentTuning.notes)
        : List.generate(_stringCount, (_) => 'E2');

    // Pad or trim to match string count
    while (_selectedNotes.length < _stringCount) {
      _selectedNotes.add('E2');
    }
    if (_selectedNotes.length > _stringCount) {
      _selectedNotes = _selectedNotes.sublist(0, _stringCount);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appUserProvider);
    ref.watch(authStateProvider);
    if (widget.bandId != null) {
      ref.watch(bandsProvider);
      ref.watch(canEditBandProvider(widget.bandId!));
    }
    final scopes = _availableScopes;
    if (!scopes.contains(_scope)) _scope = TunerPresetScope.local;
    final selectedScope = _scope;
    final saveUid = ref.read(appUserProvider).value?.uid;
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      decoration: BoxDecoration(
        color: context.mp.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(MonoPulseRadius.xlarge),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Handle bar
          Padding(
            padding: const EdgeInsets.only(top: MonoPulseSpacing.sm),
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: context.mp.borderStrong,
                borderRadius: BorderRadius.circular(MonoPulseRadius.handle),
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MonoPulseSpacing.xl,
            ),
            child: LabeledField(
              label: 'Save preset to',
              child: AppDropdownField<TunerPresetScope>(
                key: ValueKey(selectedScope),
                initialValue: _scope,

                items: scopes
                    .map(
                      (scope) => DropdownMenuItem(
                        value: scope,
                        child: Text(_scopeLabel(scope)),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) setState(() => _scope = value);
                },
              ),
            ),
          ),
          const SizedBox(height: MonoPulseSpacing.md),

          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(
              MonoPulseSpacing.xl,
              MonoPulseSpacing.lg,
              MonoPulseSpacing.xl,
              MonoPulseSpacing.md,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Custom Tuning',
                  style: MonoPulseTypography.headlineSmall.copyWith(
                    color: context.mp.textHighEmphasis,
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close, size: 24),
                  color: context.mp.textSecondary,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),

          Divider(height: 1, color: context.mp.borderSubtle),

          // Tuning name input
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MonoPulseSpacing.xl,
              vertical: MonoPulseSpacing.md,
            ),
            child: TextField(
              controller: _nameController,
              onChanged: (_) {
                if (_nameError != null) setState(() => _nameError = null);
              },
              style: MonoPulseTypography.bodyLarge.copyWith(
                color: context.mp.textHighEmphasis,
              ),
              decoration: InputDecoration(
                errorText: _nameError,
                hintText: 'Tuning name (e.g., My Open G)',
                hintStyle: MonoPulseTypography.bodyMedium.copyWith(
                  color: context.mp.textTertiary,
                ),
                filled: true,
                fillColor: context.mp.surfaceRaised,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: MonoPulseSpacing.lg,
                  vertical: MonoPulseSpacing.md,
                ),
              ),
              textCapitalization: TextCapitalization.words,
            ),
          ),

          // String editors
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(
                horizontal: MonoPulseSpacing.xl,
              ),
              itemCount: _stringCount,
              itemBuilder: (context, index) {
                final label = index < _stringLabels.length
                    ? _stringLabels[index]
                    : '${index + 1}';
                final currentNote = _selectedNotes[index];

                return Padding(
                  padding: const EdgeInsets.only(bottom: MonoPulseSpacing.sm),
                  child: _StringNotePicker(
                    stringLabel: label,
                    currentNote: currentNote,
                    noteNames: _noteNames,
                    octaves: _octaves,
                    onNoteChanged: (note) {
                      setState(() {
                        _selectedNotes[index] = note;
                      });
                    },
                  ),
                );
              },
            ),
          ),

          Divider(height: 1, color: context.mp.borderSubtle),

          // Save button
          Padding(
            padding: const EdgeInsets.all(MonoPulseSpacing.xl),
            child: SizedBox(
              width: double.infinity,
              child: CustomButton(
                onPressed: _isSaving
                    ? null
                    : () => _saveCustomTuning(selectedScope, saveUid),
                label: _isSaving ? 'Saving...' : 'Save Custom Tuning',
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<TunerPresetScope> get _availableScopes {
    final scopes = [TunerPresetScope.local];
    final user = ref.read(appUserProvider);
    if (user.isLoading || user.hasError) return scopes;
    final value = user.value;
    if (value == null || value.accessRole == 'demo') return scopes;
    try {
      if (ref.read(firebaseAuthProvider).currentUser?.uid != value.uid) {
        return scopes;
      }
    } catch (_) {
      return scopes;
    }
    scopes.add(TunerPresetScope.account);
    final bandId = widget.bandId;
    final bands = bandId == null ? null : ref.read(bandsProvider);
    final canEditBand =
        bandId != null &&
        !bands!.isLoading &&
        !bands.hasError &&
        ref.read(canEditBandProvider(bandId));
    if (canEditBand) scopes.add(TunerPresetScope.band);
    if (widget.songId != null && (bandId == null || canEditBand)) {
      scopes.add(TunerPresetScope.song);
    }
    return scopes;
  }

  String _scopeLabel(TunerPresetScope scope) => switch (scope) {
    TunerPresetScope.local => 'This device',
    TunerPresetScope.account => 'My account',
    TunerPresetScope.band => 'Current band',
    TunerPresetScope.song => 'Current song',
  };

  Future<void> _saveCustomTuning(TunerPresetScope scope, String? uid) async {
    if (!_availableScopes.contains(scope) ||
        (scope != TunerPresetScope.local &&
            ref.read(appUserProvider).value?.uid != uid)) {
      showAppSnackBar(
        context,
        'Sign in and check your band permissions before syncing this preset.',
      );
      return;
    }
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      // Inline: a snackbar would render behind this bottom sheet.
      setState(() => _nameError = 'Please enter a name for this tuning');
      return;
    }

    final tuningId = 'custom_${const Uuid().v4()}';
    final tuning = Tuning(
      id: tuningId,
      name: name,
      notes: List.from(_selectedNotes),
    );

    setState(() => _isSaving = true);
    try {
      final notifier = ref.read(tunerProvider.notifier);
      await notifier.addCustomTuning(
        tuning,
        scope: scope,
        bandId: scope == TunerPresetScope.band || scope == TunerPresetScope.song
            ? widget.bandId
            : null,
        songId: scope == TunerPresetScope.song ? widget.songId : null,
      );
      notifier.selectTuning(tuning);
      await HapticFeedback.mediumImpact();
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      showAppSnackBar(
        context,
        scope == TunerPresetScope.local ? 'The preset could not be saved.' : 'Sign in and check your band permissions before syncing this preset.',
      );
    }
  }
}

class _StringNotePicker extends StatefulWidget {
  const _StringNotePicker({
    required this.stringLabel,
    required this.currentNote,
    required this.noteNames,
    required this.octaves,
    required this.onNoteChanged,
  });

  final String stringLabel;
  final String currentNote;
  final List<String> noteNames;
  final List<int> octaves;
  final void Function(String) onNoteChanged;

  @override
  State<_StringNotePicker> createState() => _StringNotePickerState();
}

class _StringNotePickerState extends State<_StringNotePicker> {
  late String _selectedNoteName;
  late int _selectedOctave;

  @override
  void initState() {
    super.initState();
    _parseCurrentNote();
  }

  void _parseCurrentNote() {
    // Parse "E2" -> noteName="E", octave=2
    final note = widget.currentNote;
    final match = RegExp(r'^([A-G][#b]?)(-?\d+)$').firstMatch(note);
    if (match != null) {
      _selectedNoteName = _canonicalNoteName(match.group(1) ?? 'E');
      _selectedOctave = int.tryParse(match.group(2) ?? '2') ?? 2;
    } else {
      _selectedNoteName = 'E';
      _selectedOctave = 2;
    }
  }

  String _canonicalNoteName(String note) => switch (note) {
    'Db' => 'C#',
    'Eb' => 'D#',
    'Gb' => 'F#',
    'Ab' => 'G#',
    'Bb' => 'A#',
    _ => note,
  };

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // String label
        SizedBox(
          width: 32,
          child: Text(
            widget.stringLabel,
            style: MonoPulseTypography.labelMedium.copyWith(
              color: context.mp.textTertiary,
              fontWeight: MonoPulseTypography.semibold,
            ),
          ),
        ),
        const SizedBox(width: MonoPulseSpacing.md),

        // Note name dropdown
        Expanded(
          flex: 2,
          child: _DropdownSelector<String>(
            value: _selectedNoteName,
            items: widget.noteNames,
            onChanged: (value) {
              setState(() {
                _selectedNoteName = value!;
                _updateNote();
              });
            },
          ),
        ),
        const SizedBox(width: MonoPulseSpacing.md),

        // Octave dropdown
        Expanded(
          child: _DropdownSelector<int>(
            value: _selectedOctave,
            items: widget.octaves,
            onChanged: (value) {
              setState(() {
                _selectedOctave = value!;
                _updateNote();
              });
            },
          ),
        ),
      ],
    );
  }

  void _updateNote() {
    final note = '$_selectedNoteName$_selectedOctave';
    widget.onNoteChanged(note);
  }
}

class _DropdownSelector<T> extends StatelessWidget {
  const _DropdownSelector({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final T value;
  final List<T> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.mp.surfaceRaised,
        borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
        border: Border.all(color: context.mp.borderSubtle),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
          dropdownColor: context.mp.surfaceRaised,
          style: MonoPulseTypography.bodyMedium.copyWith(
            color: context.mp.textHighEmphasis,
          ),
          icon: Icon(Icons.arrow_drop_down, color: context.mp.textTertiary),
          items: items.map((item) {
            return DropdownMenuItem<T>(
              value: item,
              child: Text(item.toString(), textAlign: TextAlign.center),
            );
          }).toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }
}
