/// Dialog for exporting songs to CSV.
library;

import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/services/csv/song_csv_service.dart';
import 'package:flowgroove/services/json/song_json_codec.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../../theme/mono_pulse_theme.dart';
import '../../../../utils/snackbar.dart';
import '../../../../widgets/custom_button.dart';
import '../../../../widgets/loading_indicator.dart';

/// Opens the export dialog; the one call site for every song list.
Future<void> showSongExportDialog(BuildContext context, List<Song> songs) =>
    showDialog<void>(
      context: context,
      builder: (_) => SongExportDialog(songs: songs),
    );

/// Dialog for exporting songs to CSV file.
class SongExportDialog extends StatefulWidget {
  const SongExportDialog({required this.songs, super.key});

  /// List of songs to export.
  final List<Song> songs;

  @override
  State<SongExportDialog> createState() => _SongExportDialogState();
}

class _SongExportDialogState extends State<SongExportDialog> {
  final SongCsvService _service = SongCsvService();
  bool _isLoading = false;
  bool _exported = false;
  bool _failed = false;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.all(MonoPulseSpacing.lg),
              child: Row(
                children: [
                  const Icon(Icons.file_download),
                  const SizedBox(width: MonoPulseSpacing.md),
                  Expanded(
                    child: Text(
                      'Export Songs',
                      style: MonoPulseTypography.headlineLarge.copyWith(
                        fontWeight: MonoPulseTypography.bold,
                        color: context.mp.textHighEmphasis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Content
            Padding(
              padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
              child: _buildContent(),
            ),

            // Footer
            _buildFooter(),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const LoadingIndicator();
    }

    if (_exported) {
      return _buildSuccessContent();
    }

    return _buildExportOptions();
  }

  Widget _buildExportOptions() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_failed) ...[
          Text(
            'Export failed. Please try again.',
            style: MonoPulseTypography.bodyMedium.copyWith(
              color: MonoPulseColors.error,
            ),
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
        ],
        Text(
          'Export ${widget.songs.length} song(s) to CSV file:',
          style: MonoPulseTypography.titleMedium.copyWith(
            fontWeight: FontWeight.w500,
            color: context.mp.textHighEmphasis,
          ),
        ),
        const SizedBox(height: MonoPulseSpacing.xxl),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: MonoPulseSpacing.lg,
          runSpacing: MonoPulseSpacing.md,
          children: [
            // Save to file
            CustomButton(
              onPressed: _exportToFile,
              icon: Icons.save,
              label: 'Save to Device',
            ),
            // Share
            CustomButton(
              onPressed: _exportAndShare,
              icon: Icons.share,
              label: 'Share',
              variant: ButtonVariant.outline,
            ),
          ],
        ),
        const SizedBox(height: MonoPulseSpacing.md),
        // Copy FlowGroove Song JSON (round-trips with paste-import; AI-friendly)
        CustomButton(
          onPressed: _copyJson,
          icon: Icons.data_object,
          label: 'Copy as JSON',
          variant: ButtonVariant.outline,
        ),
        const SizedBox(height: MonoPulseSpacing.lg),
        Text(
          'CSV opens in Excel/Google Sheets. JSON is the FlowGroove Song format — '
          'paste it into an AI to edit, or back into Import.',
          style: MonoPulseTypography.bodyMedium.copyWith(
            color: context.mp.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _buildSuccessContent() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(
          Icons.check_circle,
          color: MonoPulseColors.successGreen,
          size: 64,
        ),
        const SizedBox(height: MonoPulseSpacing.lg),
        Text(
          'Export Successful!',
          style: MonoPulseTypography.titleLarge.copyWith(
            fontWeight: MonoPulseTypography.bold,
            color: context.mp.textHighEmphasis,
          ),
        ),
        const SizedBox(height: MonoPulseSpacing.sm),
        Text(
          'Songs exported to CSV',
          style: TextStyle(color: context.mp.textSecondary),
        ),
      ],
    );
  }

  Widget _buildFooter() {
    return Padding(
      padding: const EdgeInsets.all(MonoPulseSpacing.lg),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_exported ? 'Close' : 'Cancel'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportToFile() async {
    setState(() => _isLoading = true);
    final success = await _service.exportToFile(widget.songs);
    if (!mounted) return;
    setState(() {
      _exported = success ?? false;
      _failed = success == false;
      _isLoading = false;
    });
  }

  Future<void> _copyJson() async {
    final jsonStr = const SongJsonCodec().exportToString(widget.songs);
    await Clipboard.setData(ClipboardData(text: jsonStr));
    if (!mounted) return;
    showAppSnackBar(context, '${widget.songs.length} song(s) copied as JSON');
  }

  Future<void> _exportAndShare() async {
    setState(() => _isLoading = true);
    final success = await _service.exportAndShare(widget.songs);
    if (!mounted) return;
    setState(() {
      _exported = success;
      _failed = !success;
      _isLoading = false;
    });
    if (success) {
      Navigator.of(context).pop();
    }
  }
}
