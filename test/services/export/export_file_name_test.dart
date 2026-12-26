import 'package:flowgroove/services/export/chordpro_export.dart';
import 'package:flowgroove/services/export/lab_markdown.dart';
import 'package:flowgroove/services/export/pdf_service.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

class _Share extends SharePlatform {
  final names = <String>[];

  @override
  Future<ShareResult> share(ShareParams params) async {
    names.addAll(params.fileNameOverrides!);
    return const ShareResult('', ShareResultStatus.success);
  }
}

void main() {
  test('exported files keep non-Latin names', () async {
    final share = _Share();
    SharePlatform.instance = share;
    const title = 'Кино: Ночь / 2';
    await shareChordProText('x', title);
    await shareLabMarkdown('x', title);
    expect(share.names, ['Кино Ночь  2.cho', 'Кино Ночь  2_lab.md']);
    final setlist = Setlist(
      id: 's',
      bandId: '',
      name: title,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    expect(
      PdfService.setlistFileName(setlist, SetlistPdfLayout.detailed, null, []),
      'Кино_Ночь_2_setlist.pdf',
    );
  });
}
