import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
// ignore: implementation_imports
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flowgroove/screens/songs/components/csv_import_export/song_export_dialog.dart';
import 'package:flowgroove/screens/songs/components/csv_import_export/song_import_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Every file window is closed by the user; saving can be made to fail.
class _Picker extends FilePickerPlatform {
  bool failSave = false;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
    AndroidSAFOptions? androidSafOptions,
  }) async => null;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async => failSave ? throw Exception('disk full') : null;
}

void main() {
  final picker = _Picker();
  setUp(() {
    FilePickerPlatform.instance = picker;
    picker.failSave = false;
  });

  Future<void> pump(WidgetTester tester, Widget dialog) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: dialog)));

  testWidgets('closing the file window goes back to the import options', (
    tester,
  ) async {
    await pump(tester, const SongImportDialog(librarySongs: []));
    await tester.tap(find.text('Select CSV file'));
    await tester.pumpAndSettle();
    expect(find.text('Ready to import'), findsNothing);
    expect(find.text('Select CSV file'), findsOneWidget);
  });

  testWidgets('a failed export says so; a cancelled one does not', (
    tester,
  ) async {
    await pump(tester, const SongExportDialog(songs: []));
    await tester.tap(find.text('Save to Device'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Export failed'), findsNothing);

    picker.failSave = true;
    await tester.tap(find.text('Save to Device'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Export failed'), findsOneWidget);
  });
}
