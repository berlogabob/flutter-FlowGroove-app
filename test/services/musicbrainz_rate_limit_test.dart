import 'package:flowgroove/services/musicbrainz_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('searches started together are still sent a second apart', () async {
    final sent = Stopwatch()..start();
    final times = <int>[];
    final service = MusicBrainzService(
      client: MockClient((request) async {
        times.add(sent.elapsedMilliseconds);
        return http.Response('{"recordings": []}', 200);
      }),
    );

    await Future.wait([
      for (final title in ['one', 'two', 'three'])
        service.searchRecording(title: title),
    ]);

    expect(times, hasLength(3));
    // A little slack for timer rounding.
    expect(times[1] - times[0], greaterThanOrEqualTo(950));
    expect(times[2] - times[1], greaterThanOrEqualTo(950));
  });
}
