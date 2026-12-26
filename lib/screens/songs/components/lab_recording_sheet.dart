import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../../../providers/data/data_providers.dart';
import '../../../services/audio/audio_file_cache.dart';
import '../../../services/audio/audio_markers.dart';
import '../../../services/audio/audio_note_edit.dart';
import '../../../services/audio/audio_note_recorder.dart';
import '../../../services/audio/song_copy.dart';
import '../../../services/audio/song_encoder.dart';
import '../../../services/audio/song_peaks.dart';
import '../../../services/audio/take_splitter.dart';
import '../../../services/audio/unsent_takes.dart';
import '../../../theme/mono_pulse_theme.dart';
import '../../../utils/picked_file.dart';
import '../../../utils/snackbar.dart';
import '../../../widgets/app_sheet.dart';
import '../../../widgets/confirmation_dialog.dart';
import '../../../widgets/custom_button.dart';
import '../../../widgets/custom_text_field.dart';

enum _RecordingPermissionState {
  granted,
  denied,
  permanentlyDenied,
  unavailable,
}

/// Result of the recording sheet (#69): audio bytes + metadata for upload.
class LabRecordingResult {
  LabRecordingResult({
    required this.bytes,
    required this.ext,
    this.title,
    this.notes,
    this.peaks = const [],
    this.peaksRms = false,
    this.markers = const [],
    this.durationMs,
    this.parts = const [],
  });

  final Uint8List bytes;
  final String ext;
  final String? title;
  final String? notes;

  /// Waveform bars for the audio note editor. Empty for attached files, whose
  /// levels we never saw.
  final List<int> peaks;
  final bool peaksRms;

  /// Cue points / chapters read from an attached file before conversion.
  final List<FileMarker> markers;

  /// Known when an attached file was converted to AAC here.
  final int? durationMs;

  /// Empty for a single recording; otherwise upload each selected part.
  final List<LabRecordingResult> parts;
}

Future<LabRecordingResult?> showLabRecordingSheet(
  BuildContext context, {
  bool autoStart = false,
  TakeDraft Function()? newDraft,
}) => showAppSheet<LabRecordingResult>(
  context: context,
  // The sheet draws its own, so that a swipe on it can be held back like a
  // swipe anywhere else.
  showDragHandle: false,
  builder: (_) => LabRecordingSheet(autoStart: autoStart, newDraft: newDraft),
);

/// Capture-or-attach sheet for Song Lab audio ideas (#69). Capture, don't
/// edit: record / pick a file, name it, add manual timestamp notes
/// ("00:42 good chorus entry"). Live amplitude bars while recording;
/// no playback waveform, no DAW — by design.
class LabRecordingSheet extends StatefulWidget {
  const LabRecordingSheet({this.autoStart = false, this.newDraft, super.key});

  /// Start recording as soon as the sheet opens (Home "Audio note", #145).
  final bool autoStart;

  /// Where each recording is written while it runs.
  final TakeDraft Function()? newDraft;

  @override
  State<LabRecordingSheet> createState() => _LabRecordingSheetState();
}

class _TakePart {
  _TakePart(this.startMs, this.endMs, int number)
    : title = TextEditingController(text: 'Part $number');

  final int startMs;
  final int endMs;
  final TextEditingController title;
  bool included = true;
}

class _LabRecordingSheetState extends State<LabRecordingSheet> {
  final _title = TextEditingController();
  final _notes = TextEditingController();
  final _recorder = AudioRecorder();

  bool _recording = false;
  int _elapsed = 0;
  Timer? _ticker;
  final List<double> _amps = [];
  Uint8List? _bytes;
  String _ext = AudioNoteRecorder.extension;
  String? _pickedName;
  String _convertingName = '';
  List<int> _peaks = const [];
  List<FileMarker> _markers = const [];
  int? _durationMs;
  bool _converting = false;
  bool _analysing = false;
  List<_TakePart> _parts = [];
  static const _maxUploadBytes = 100 * 1024 * 1024;

  void _clearParts() {
    for (final part in _parts) {
      part.title.dispose();
    }
    _parts = [];
  }

  AudioNoteRecorder? _noteRecorder;

  /// Stop before the 25MB Storage cap. Native records AAC (~16kB/s, so ~26 min
  /// fits); web is stuck with uncompressed WAV at ~88kB/s, hence the gulf.
  static const int _maxSeconds = kIsWeb ? 240 : 1500;

  bool get _isSecureWebContext {
    if (!kIsWeb) return true;
    final uri = Uri.base;
    return uri.scheme == 'https' ||
        uri.host == 'localhost' ||
        uri.host == '127.0.0.1' ||
        uri.host == '::1';
  }

  bool get _canOpenPermissionSettings =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<_RecordingPermissionState> _permissionStatus() async {
    if (!_isSecureWebContext) return _RecordingPermissionState.unavailable;
    try {
      final status = await Permission.microphone.status;
      if (status.isGranted || status.isLimited) {
        return _RecordingPermissionState.granted;
      }
      if (status.isPermanentlyDenied || status.isRestricted) {
        return _RecordingPermissionState.permanentlyDenied;
      }
      return _RecordingPermissionState.denied;
    } catch (_) {
      try {
        final granted = await _recorder.hasPermission(request: false);
        return granted
            ? _RecordingPermissionState.granted
            : _RecordingPermissionState.denied;
      } catch (_) {
        return _RecordingPermissionState.unavailable;
      }
    }
  }

  Future<_RecordingPermissionState> _requestPermission() async {
    if (!_isSecureWebContext) return _RecordingPermissionState.unavailable;
    try {
      final status = await Permission.microphone.request();
      if (status.isGranted || status.isLimited) {
        return _RecordingPermissionState.granted;
      }
      if (status.isPermanentlyDenied || status.isRestricted) {
        return _RecordingPermissionState.permanentlyDenied;
      }
      return _RecordingPermissionState.denied;
    } catch (_) {
      try {
        final granted = await _recorder.hasPermission();
        return granted
            ? _RecordingPermissionState.granted
            : _RecordingPermissionState.denied;
      } catch (_) {
        return _RecordingPermissionState.unavailable;
      }
    }
  }

  Future<void> _openPermissionSettings() => openAppSettings();

  Future<bool> _ensureMicrophonePermission() async {
    if (!_isSecureWebContext) {
      if (mounted) {
        showAppSnackBar(
          context,
          'Recording needs a secure (https) connection.',
          error: true,
        );
      }
      return false;
    }

    var permission = await _permissionStatus();
    if (permission != _RecordingPermissionState.granted &&
        permission != _RecordingPermissionState.permanentlyDenied &&
        permission != _RecordingPermissionState.unavailable) {
      permission = await _requestPermission();
    }
    if (permission == _RecordingPermissionState.granted) return true;
    if (!mounted) return false;

    switch (permission) {
      case _RecordingPermissionState.permanentlyDenied:
        showAppSnackBar(
          context,
          'Microphone access is blocked. Allow it in device settings to record.',
          error: true,
          actionLabel: _canOpenPermissionSettings ? 'Open settings' : null,
          onAction: _canOpenPermissionSettings
              ? () => unawaited(_openPermissionSettings())
              : null,
        );
      case _RecordingPermissionState.denied:
        showAppSnackBar(
          context,
          'Allow microphone access to record an audio idea.',
          error: true,
        );
      case _RecordingPermissionState.unavailable:
        showAppSnackBar(
          context,
          'Microphone recording is unavailable on this device.',
          error: true,
        );
      case _RecordingPermissionState.granted:
        break;
    }
    return false;
  }

  /// The start or stop under way: one at a time, and [dispose] waits for it.
  Future<void>? _work;

  /// The next Stop then ends the take whatever the microphone answers.
  bool _stopFailed = false;
  bool _stoppedEarly = false;

  /// On disk: the take being recorded, and the one the sheet holds.
  TakeDraft? _liveDraft;
  TakeDraft? _heldDraft;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // No microphone in the background: silence would be recorded as music.
    _lifecycle = AppLifecycleListener(
      onHide: () => unawaited(_stop(early: true)),
    );
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_toggleRecord());
      });
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _ticker?.cancel();
    unawaited(_release());
    _clearParts();
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  /// Runs [step] unless a start or a stop is already under way.
  Future<void> _alone(Future<void> Function() step) async {
    if (_work != null) return;
    final work = _work = step();
    try {
      await work;
    } finally {
      _work = null;
    }
  }

  /// Lets go of the microphone once the start or stop under way is done.
  Future<void> _release() async {
    if (_work != null) await _work;
    final recorder = _noteRecorder;
    if (recorder != null && recorder.isRecording) {
      // Disposing the recorder below frees the microphone too.
      unawaited(recorder.cancel().catchError((_) {}));
    }
    await _recorder.dispose();
  }

  /// The Record / Stop button, and the automatic start.
  Future<void> _toggleRecord() async {
    if (_recording) return _stop();
    if (_work != null) return;
    if (_bytes != null && !await _askDiscard()) return;
    await _alone(_start);
    // Left the app while the microphone was opening.
    final app = WidgetsBinding.instance.lifecycleState;
    if (app == AppLifecycleState.hidden || app == AppLifecycleState.paused) {
      await _stop(early: true);
    }
  }

  Future<void> _pickFile() async {
    if (_bytes != null && !await _askDiscard()) return;
    final file = await FilePicker.pickFile(type: FileType.audio);
    if (file == null) return;
    if (!mounted) return;
    final ext = (file.extension ?? 'm4a').toLowerCase();
    setState(() {
      _convertingName = file.name;
      _converting = true;
    });
    try {
      final bytes = await readPickedBytes(file);
      // Markers live in the original; the AAC copy can't carry them.
      final markers = readAudioMarkers(bytes);
      // Masters are huge (a 3 min 24-bit WAV is ~50MB); practice needs AAC.
      // One kind of file on every device, starting on the sample the
      // original starts on, so nothing kept against it moves.
      final kept = await songImportOf(
        bytes,
        ext,
        copyOf: (source) =>
            songCopier.copyOf(source, path: kIsWeb ? null : file.path),
      );
      // Android's older converter, for a phone whose encoder the copier
      // could not vouch for: better its copy, which starts later by the
      // encoder's lead-in (the markers are moved to match), than a master.
      final aac =
          kept.ext == 'aac' ||
              kIsWeb ||
              defaultTargetPlatform != TargetPlatform.android ||
              file.path == null
          ? null
          : await transcodeToAac(file.path!);
      final copyMs = aac?.durationMs ?? kept.durationMs;
      // The picture of a copy the copier made: read back at 1 kHz, which a
      // browser cannot do (there it is drawn when the song is first opened).
      var peaks = aac?.peaks;
      if (peaks == null && kept.durationMs != null && !kIsWeb) {
        try {
          peaks = await decodeSongPeaks(kept.bytes);
        } catch (_) {
          // No picture is no reason to lose the import.
        }
      }
      if (!mounted) return;
      // Only now is there something to put in place of the take before it.
      unawaited(_heldDraft?.close(discard: true));
      _heldDraft = null;
      setState(() {
        _clearParts();
        _pickedName = file.name;
        _bytes = aac?.bytes ?? kept.bytes;
        _ext = aac != null ? 'aac' : kept.ext;
        _peaks = peaks ?? const [];
        _durationMs = copyMs;
        // That older converter's copy starts later by the priming.
        _markers = [
          for (final m in markers)
            FileMarker(
              ms: m.ms == 0 ? 0 : m.ms + (aac?.primingMs ?? 0),
              name: m.name,
            ),
        ];
      });
      final copy = _bytes;
      // The review of a long take is Android's, as before the copier: on a
      // Mac or an iPad it would be a new step (the owner's call), and a
      // browser cannot read audio at 2 kHz to find the gaps.
      final reviewsParts =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      if (reviewsParts &&
          copy != null &&
          copyMs != null &&
          copyMs > 20 * 60 * 1000) {
        setState(() => _analysing = true);
        Int16List? pcm;
        try {
          pcm = await decodeSongPcm(copy, sampleRate: 2000, durationMs: copyMs);
        } catch (_) {
          // Decoder unavailable: still offer the one-part review step.
        }
        final cuts = pcm == null ? <int>[] : suggestTakeCuts(pcm, 2000);
        if (!mounted) return;
        final boundaries = [0, ...cuts, copyMs];
        setState(() {
          _parts = [
            for (var i = 0; i < boundaries.length - 1; i++)
              _TakePart(boundaries[i], boundaries[i + 1], i + 1),
          ];
        });
      }
    } catch (_) {
      if (mounted) {
        showAppSnackBar(context, "Couldn't prepare the recording", error: true);
      }
      return;
    } finally {
      if (mounted) {
        setState(() {
          _converting = false;
          _analysing = false;
        });
      }
    }
    if (!mounted) return;
    if (_title.text.isEmpty && file.name.isNotEmpty) {
      _title.text = file.name.replaceAll(RegExp(r'\.\w+$'), '');
    }
  }

  String get _statusLine {
    if (_recording) {
      final m = (_elapsed ~/ 60).toString().padLeft(2, '0');
      final s = (_elapsed % 60).toString().padLeft(2, '0');
      // Warn before the cap stops the take out from under them, not after.
      final left = _maxSeconds - _elapsed;
      final warning = left <= 60 ? ' · ${left}s left' : '';
      return 'Recording… $m:$s$warning';
    }
    if (_analysing) return 'Finding songs…';
    if (_converting) return 'Converting $_convertingName…';
    if (_bytes != null) {
      final mb = (_bytes!.length / (1024 * 1024)).toStringAsFixed(1);
      return _pickedName != null
          ? '$_pickedName · ${mb}MB'
          : '${_stoppedEarly ? 'Recording stopped early' : 'Recording ready'} · ${mb}MB';
    }
    const limit = _maxSeconds ~/ 60;
    return 'Record an idea (up to $limit min) or attach a file';
  }

  LabRecordingResult _result({List<LabRecordingResult> parts = const []}) =>
      LabRecordingResult(
        bytes: _bytes!,
        ext: _ext,
        title: _title.text.trim().isEmpty ? null : _title.text.trim(),
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        peaks: _peaks,
        peaksRms: true,
        markers: _markers,
        durationMs: _durationMs,
        parts: parts,
      );

  void _saveParts() {
    final results = <LabRecordingResult>[];
    for (final part in _parts.where((part) => part.included)) {
      final bytes = trimAudio(
        _bytes!,
        startMs: part.startMs,
        endMs: part.endMs,
      );
      if (bytes == null || bytes.isEmpty || bytes.length >= _maxUploadBytes) {
        showAppSnackBar(
          context,
          '${part.title.text}: ${bytes == null || bytes.isEmpty ? "couldn’t cut audio" : "exceeds 100MB — trim before uploading"}',
          error: true,
        );
        return;
      }
      results.add(
        LabRecordingResult(
          bytes: bytes,
          ext: 'aac',
          title: part.title.text.trim().isEmpty
              ? 'Part ${_parts.indexOf(part) + 1}'
              : part.title.text.trim(),
          notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
          peaks: trimPeaks(
            _peaks,
            part.startMs / _durationMs!,
            part.endMs / _durationMs!,
          ),
          peaksRms: true,
          markers: [
            for (final marker in _markers)
              if (marker.ms >= part.startMs && marker.ms < part.endMs)
                FileMarker(
                  ms: marker.ms - cutStartMs(_bytes!, part.startMs),
                  name: marker.name,
                ),
          ],
          durationMs: part.endMs - part.startMs,
        ),
      );
    }
    Navigator.pop(context, _result(parts: results));
  }

  String _partTime(int ms) {
    final seconds = ms ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  Widget _longRecordingStep() {
    final count = _parts.where((part) => part.included).length;
    final tooBig = _bytes!.length >= _maxUploadBytes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Long recording', style: Theme.of(context).textTheme.titleLarge),
        if (_parts.length == 1)
          const Text('No gaps found — upload as one or trim later'),
        for (var i = 0; i < _parts.length; i++) ...[
          const SizedBox(height: MonoPulseSpacing.md),
          Row(
            children: [
              Checkbox(
                value: _parts[i].included,
                onChanged: (value) =>
                    setState(() => _parts[i].included = value ?? false),
              ),
              Expanded(
                child: CustomTextField(
                  label:
                      'Part ${i + 1} ${_partTime(_parts[i].startMs)}–${_partTime(_parts[i].endMs)}',
                  controller: _parts[i].title,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: MonoPulseSpacing.md),
        if (tooBig) const Text('100MB per file max — select smaller parts.'),
        Wrap(
          spacing: MonoPulseSpacing.sm,
          children: [
            TextButton(
              onPressed: () => Navigator.maybePop(context),
              child: const Text('Cancel'),
            ),
            CustomButton(
              onPressed: tooBig
                  ? null
                  : () => Navigator.pop(context, _result()),
              label: 'Upload as one',
              variant: ButtonVariant.outline,
            ),
            CustomButton(
              onPressed: count == 0 ? null : _saveParts,
              label: 'Upload $count parts',
            ),
          ],
        ),
      ],
    );
  }

  /// Closing now would lose a take: one still running, or one not saved.
  bool get _holdsTake => _recording || _bytes != null;

  Future<void> _confirmDiscard() async {
    if (!await _askDiscard() || !mounted) return;
    unawaited(_liveDraft?.close(discard: true));
    unawaited(_heldDraft?.close(discard: true));
    Navigator.pop(context);
  }

  /// Asked before a take is thrown away or replaced. True when the person
  /// agrees and the sheet is still open.
  Future<bool> _askDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (_) => const ConfirmationDialog(
        title: 'Discard recording?',
        message: 'This recording is not saved yet.',
        confirmLabel: 'Discard',
        cancelLabel: 'Keep',
      ),
    );
    return discard == true && mounted;
  }

  Future<void> _start() async {
    try {
      if (!await _ensureMicrophonePermission()) return;
      if (!mounted || !(ModalRoute.of(context)?.isActive ?? true)) return;
      // Streamed capture in a sliceable format (AAC on native, WAV on web), so
      // the editor can trim a take without an ffmpeg-sized dependency (#150).
      final recorder = _noteRecorder ??= AudioNoteRecorder(_recorder);
      _liveDraft = widget.newDraft?.call();
      recorder
        ..onAudio = _liveDraft?.add
        ..onInterrupted = () {
          unawaited(_stop(early: true));
        }
        ..onLevel = (dbfs) {
          if (!mounted) return;
          setState(() {
            _amps.add(dbfs);
            if (_amps.length > _RecordingWavePainter.maxBars) {
              _amps.removeAt(0);
            }
          });
        };
      _amps.clear();
      await recorder.start();
    } catch (_) {
      if (mounted) {
        showAppSnackBar(
          context,
          "Couldn't start recording. Try again.",
          error: true,
        );
      }
      return;
    }
    if (!mounted) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _elapsed++);
      if (_recording && _elapsed >= _maxSeconds) unawaited(_stop());
    });
    // The take before this one stays until this one is ready.
    setState(() {
      _elapsed = 0;
      _stopFailed = false;
      _recording = true;
    });
  }

  /// [early] when the phone ends the take, not the person: nobody is there to
  /// try again, so what was captured is kept whatever the microphone answers.
  Future<void> _stop({bool early = false}) => _alone(() async {
    final recorder = _noteRecorder;
    if (!_recording || recorder == null) return;
    final Uint8List bytes;
    try {
      bytes = await recorder.stop(force: early || _stopFailed);
    } catch (_) {
      _stopFailed = true;
      if (mounted) {
        showAppSnackBar(
          context,
          "Couldn't stop recording. Tap Stop again.",
          error: true,
        );
      }
      return;
    }
    _ticker?.cancel();
    if (!mounted) return;
    // Anything that won't parse as audio (a header-only WAV, an empty AAC
    // stream) isn't a recording and must not overwrite a good take.
    final hasAudio = audioDurationMs(bytes) != null;
    unawaited((hasAudio ? _heldDraft : _liveDraft)?.close(discard: true));
    if (hasAudio) _heldDraft = _liveDraft;
    _liveDraft = null;
    setState(() {
      if (hasAudio) {
        _bytes = bytes;
        _ext = AudioNoteRecorder.extension;
        _peaks = peaksFromLevels(recorder.levels);
        _pickedName = null;
        _markers = const [];
        _durationMs = null;
        _stoppedEarly = early;
      }
      _recording = false;
    });
  });

  @override
  Widget build(BuildContext context) {
    // A tap outside, Back and Cancel all ask the route first. A swipe down
    // does not, so the sheet takes the drag itself while it holds a take.
    return PopScope(
      canPop: !_holdsTake,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmDiscard());
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: _holdsTake ? (_) {} : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetHandle(),
            Flexible(child: _content(context)),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final canSave =
        _bytes != null &&
        !_recording &&
        !_converting &&
        _bytes!.length < _maxUploadBytes;
    return Padding(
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
            Text('Audio idea', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: MonoPulseSpacing.xs),
            Text(
              _statusLine,
              style: MonoPulseTypography.bodySmall.copyWith(
                color: _recording
                    ? MonoPulseColors.accentOrange
                    : context.mp.textSecondary,
              ),
            ),
            if (_recording) ...[
              const SizedBox(height: MonoPulseSpacing.sm),
              CustomPaint(
                size: const Size(double.infinity, 36),
                painter: _RecordingWavePainter(List.of(_amps)),
              ),
            ],
            const SizedBox(height: MonoPulseSpacing.md),
            if (_parts.isNotEmpty && !_converting)
              _longRecordingStep()
            else ...[
              Row(
                children: [
                  Expanded(
                    child: CustomButton(
                      onPressed: _converting ? null : _toggleRecord,
                      icon: _recording ? Icons.stop : Icons.mic,
                      label: _recording ? 'Stop' : 'Record',
                      variant: ButtonVariant.tonal,
                    ),
                  ),
                  const SizedBox(width: MonoPulseSpacing.md),
                  Expanded(
                    child: CustomButton(
                      onPressed: _recording || _converting ? null : _pickFile,
                      icon: Icons.attach_file,
                      label: 'Attach file',
                      variant: ButtonVariant.outline,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: MonoPulseSpacing.md),
              CustomTextField(
                label: 'Title (e.g. "Bridge riff idea")',
                controller: _title,
              ),
              const SizedBox(height: MonoPulseSpacing.md),
              CustomTextField(
                label: 'Timestamp notes (optional)',
                controller: _notes,
                maxLines: 3,
                hint: '00:42 good chorus entry\n01:15 tempo drops',
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
              if (_bytes != null && _bytes!.length >= _maxUploadBytes)
                const Text('100MB per file max — choose a smaller file.'),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.maybePop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: MonoPulseSpacing.sm),
                  CustomButton(
                    onPressed: canSave
                        ? () => Navigator.pop(context, _result())
                        : null,
                    label: 'Save',
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Rolling live-amplitude bars shown while recording. Input is dBFS from
/// `record`'s amplitude stream (~-160..0); mapped linearly from a -60dB
/// floor so speech/instrument levels use most of the bar height.
class _RecordingWavePainter extends CustomPainter {
  _RecordingWavePainter(this.amps);

  static const maxBars = 48;
  final List<double> amps;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = MonoPulseColors.accentOrange
      ..strokeWidth = size.width / maxBars * 0.6
      ..strokeCap = StrokeCap.round;
    final step = size.width / maxBars;
    final mid = size.height / 2;
    for (var i = 0; i < amps.length; i++) {
      final norm = ((amps[i] + 60) / 60).clamp(0.05, 1.0);
      final h = norm * size.height / 2;
      final x = (maxBars - amps.length + i) * step + step / 2;
      canvas.drawLine(Offset(x, mid - h), Offset(x, mid + h), paint);
    }
  }

  @override
  bool shouldRepaint(_RecordingWavePainter oldDelegate) =>
      oldDelegate.amps != amps;
}

/// Minimal play/pause for a recording entry — capture, don't edit (#69).
class LabAudioPlayer extends ConsumerStatefulWidget {
  const LabAudioPlayer({required this.url, this.recordingTitle, super.key});

  final String url;
  final String? recordingTitle;

  @override
  ConsumerState<LabAudioPlayer> createState() => _LabAudioPlayerState();
}

class _LabAudioPlayerState extends ConsumerState<LabAudioPlayer> {
  final _player = AudioPlayer();
  bool _loaded = false;
  bool _loading = false;

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_loading) return;
    _loading = true;
    try {
      await _playOrPause();
    } catch (_) {
      if (mounted) {
        showAppSnackBar(
          context,
          "Couldn't play the recording. Check your connection.",
          error: true,
        );
      }
    } finally {
      _loading = false;
    }
  }

  Future<void> _playOrPause() async {
    if (_player.playing) {
      await _player.pause();
      return;
    }
    if (!_loaded) {
      var cached = false;
      try {
        final file = await audioFileCache(
          widget.url,
          ref.read(audioBytesFetcherProvider),
        );
        if (file != null) {
          await _player.setFilePath(file.path);
          cached = true;
        }
      } catch (_) {}
      if (!cached) await _player.setUrl(widget.url);
      if (!mounted) return;
      _loaded = true;
    }
    if (_player.processingState == ProcessingState.completed) {
      await _player.seek(Duration.zero);
    }
    unawaited(_player.play());
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PlayerState>(
      stream: _player.playerStateStream,
      builder: (context, snapshot) {
        final playing = snapshot.data?.playing ?? false;
        final done =
            snapshot.data?.processingState == ProcessingState.completed;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              visualDensity: widget.recordingTitle == null
                  ? VisualDensity.compact
                  : VisualDensity.standard,
              tooltip: widget.recordingTitle == null
                  ? null
                  : '${playing && !done ? 'Pause' : 'Play'} ${widget.recordingTitle}',
              icon: Icon(
                playing && !done ? Icons.pause_circle : Icons.play_circle,
                color: MonoPulseColors.accentOrange,
              ),
              onPressed: _toggle,
            ),
            StreamBuilder<Duration>(
              stream: _player.positionStream,
              builder: (context, pos) {
                final p = pos.data ?? Duration.zero;
                final total = _player.duration ?? Duration.zero;
                String f(Duration d) =>
                    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
                return Text(
                  _loaded ? '${f(p)} / ${f(total)}' : 'Play',
                  style: MonoPulseTypography.bodySmall.copyWith(
                    color: context.mp.textSecondary,
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }
}
