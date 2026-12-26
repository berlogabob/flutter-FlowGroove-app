import 'dart:async';

import 'package:flowgroove/config/config_validator.dart';
import 'package:flowgroove/main.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/metronome_session_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the app starts when local storage cannot open', () async {
    MetronomeSessionRepository.storageReady = false;
    // No path_provider here, so Hive cannot open.
    await openLocalHistory();
    expect(MetronomeSessionRepository.storageReady, isFalse);
  });

  test('the licences page names every bundled font', () async {
    final fonts = [
      await for (final licence in fontLicenses()) ...licence.packages,
    ];
    expect(fonts, ['Marcellus', 'Roboto', 'Source Serif 4']);
  });

  testWidgets('Retry on the configuration error starts again', (tester) async {
    var retries = 0;
    await tester.pumpWidget(
      ConfigErrorApp(
        exception: ConfigValidationException(
          'bad',
          errors: const ['No key'],
          warnings: const [],
        ),
        onRetry: () => retries++,
      ),
    );
    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    expect(retries, 1);
  });

  group('downloading a recording', () {
    final url = Uri.parse('https://example.com/take.aac');
    const stall = Duration(milliseconds: 50);

    test('gives up when the connection stalls', () async {
      final body = StreamController<List<int>>()..add([1]);
      addTearDown(body.close);
      final client = MockClient.streaming(
        (_, _) async => http.StreamedResponse(body.stream, 200),
      );
      await expectLater(
        readAudioBytes(url, client: client, stall: stall),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('a slow but moving download is finished', () async {
      final client = MockClient.streaming(
        (_, _) async => http.StreamedResponse(
          Stream.periodic(const Duration(milliseconds: 20), (i) => [i]).take(6),
          200,
        ),
      );
      expect(await readAudioBytes(url, client: client, stall: stall), [
        0, 1, 2, 3, 4, 5, //
      ]);
    });

    test('a refused download is an error, not a recording', () async {
      final client = MockClient((_) async => http.Response('no', 403));
      await expectLater(
        readAudioBytes(url, client: client, stall: stall),
        throwsA(isA<http.ClientException>()),
      );
    });
  });
}
