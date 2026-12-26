import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_delta.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a damaged beat pattern key is left out, not made into a huge grid', () {
    const pattern = {'0-0': 'accent', '500-0': 'silent', 'x-1': 'silent'};
    const expected = [
      [BeatMode.accent],
    ];
    expect(Song.fromJson(const {'beatModes': pattern}).beatModes, expected);
    expect(
      CanonicalSong.fromJson(const {
        'id': 'c1',
        'title': 'T',
        'artist': 'A',
        'baseBeatModes': pattern,
      }).baseBeatModes,
      expected,
    );
    expect(
      SongDelta.fromJson(const {'beatModes': pattern}).beatModes,
      expected,
    );
  });

  group('BeatMode Enum', () {
    group('Enum Values', () {
      test('has three values: normal, accent, silent', () {
        expect(BeatMode.values.length, 3);
        expect(BeatMode.values, contains(BeatMode.normal));
        expect(BeatMode.values, contains(BeatMode.accent));
        expect(BeatMode.values, contains(BeatMode.silent));
      });

      test('normal is the default/first value', () {
        expect(BeatMode.normal.index, 0);
      });

      test('accent is the second value', () {
        expect(BeatMode.accent.index, 1);
      });

      test('silent is the third value', () {
        expect(BeatMode.silent.index, 2);
      });
    });

    group('BeatMode.name', () {
      test('normal has name "normal"', () {
        expect(BeatMode.normal.name, 'normal');
      });

      test('accent has name "accent"', () {
        expect(BeatMode.accent.name, 'accent');
      });

      test('silent has name "silent"', () {
        expect(BeatMode.silent.name, 'silent');
      });
    });

    group('BeatMode from string', () {
      test('parses "normal" correctly', () {
        final mode = BeatMode.values.firstWhere(
          (m) => m.name == 'normal',
          orElse: () => BeatMode.normal,
        );
        expect(mode, BeatMode.normal);
      });

      test('parses "accent" correctly', () {
        final mode = BeatMode.values.firstWhere(
          (m) => m.name == 'accent',
          orElse: () => BeatMode.normal,
        );
        expect(mode, BeatMode.accent);
      });

      test('parses "silent" correctly', () {
        final mode = BeatMode.values.firstWhere(
          (m) => m.name == 'silent',
          orElse: () => BeatMode.normal,
        );
        expect(mode, BeatMode.silent);
      });

      test('falls back to normal for unknown string', () {
        final mode = BeatMode.values.firstWhere(
          (m) => m.name == 'unknown',
          orElse: () => BeatMode.normal,
        );
        expect(mode, BeatMode.normal);
      });
    });

    group('BeatMode cycling', () {
      test('can cycle from normal to accent', () {
        final nextMode = BeatMode.normal.next();
        expect(nextMode, BeatMode.accent);
      });

      test('can cycle from accent to silent', () {
        final nextMode = BeatMode.accent.next();
        expect(nextMode, BeatMode.silent);
      });

      test('can cycle from silent to normal', () {
        final nextMode = BeatMode.silent.next();
        expect(nextMode, BeatMode.normal);
      });

      test('full cycle returns to start', () {
        var mode = BeatMode.normal;
        mode = mode.next(); // accent
        mode = mode.next(); // silent
        mode = mode.next(); // normal
        expect(mode, BeatMode.normal);
      });
    });

    group('BeatMode semantics', () {
      test('normal mode represents default behavior', () {
        expect(BeatMode.normal.name, 'normal');
      });

      test('accent mode represents emphasized beat', () {
        expect(BeatMode.accent.name, 'accent');
      });

      test('silent mode represents muted/visual-only beat', () {
        expect(BeatMode.silent.name, 'silent');
      });
    });

    group('BeatMode in collections', () {
      test('can be used in List', () {
        final modes = [BeatMode.normal, BeatMode.accent, BeatMode.silent];
        expect(modes.length, 3);
        expect(modes[0], BeatMode.normal);
        expect(modes[1], BeatMode.accent);
        expect(modes[2], BeatMode.silent);
      });

      test('can be used in 2D List', () {
        final modes2D = [
          [BeatMode.accent, BeatMode.normal],
          [BeatMode.silent, BeatMode.normal],
        ];
        expect(modes2D.length, 2);
        expect(modes2D[0][0], BeatMode.accent);
        expect(modes2D[1][0], BeatMode.silent);
      });

      test('can be filtered', () {
        final modes = [
          BeatMode.normal,
          BeatMode.accent,
          BeatMode.silent,
          BeatMode.accent,
        ];
        final accents = modes.where((m) => m == BeatMode.accent).toList();
        expect(accents.length, 2);
      });

      test('can be mapped to names', () {
        final modes = [BeatMode.normal, BeatMode.accent, BeatMode.silent];
        final names = modes.map((m) => m.name).toList();
        expect(names, ['normal', 'accent', 'silent']);
      });
    });

    group('BeatMode equality', () {
      test('same enum values are equal', () {
        expect(BeatMode.normal, BeatMode.normal);
        expect(BeatMode.accent, BeatMode.accent);
        expect(BeatMode.silent, BeatMode.silent);
      });

      test('different enum values are not equal', () {
        expect(BeatMode.normal, isNot(BeatMode.accent));
        expect(BeatMode.accent, isNot(BeatMode.silent));
        expect(BeatMode.silent, isNot(BeatMode.normal));
      });
    });
  });

  group('resolveClickFrequency — three independent pitch tiers', () {
    double freq({
      required BeatMode mode,
      required bool isMainBeat,
      bool accentEnabled = true,
    }) => resolveClickFrequency(
      mode: mode,
      isMainBeat: isMainBeat,
      accentEnabled: accentEnabled,
      primaryFrequency: 1600,
      subdivisionFrequency: 800,
      accentFrequency: 2000,
    );

    test('main beat uses the primary pitch when accents are enabled', () {
      expect(freq(mode: BeatMode.normal, isMainBeat: true), 1600);
    });

    test('non-main subdivision uses the subdivision pitch', () {
      expect(freq(mode: BeatMode.normal, isMainBeat: false), 800);
    });

    test(
      'marked-accent cell uses the dedicated accent pitch, even off-beat',
      () {
        expect(freq(mode: BeatMode.accent, isMainBeat: false), 2000);
        expect(freq(mode: BeatMode.accent, isMainBeat: true), 2000);
      },
    );

    test(
      'accent pitch is independent of the primary pitch on the main beat',
      () {
        expect(freq(mode: BeatMode.accent, isMainBeat: true), 2000);
        expect(freq(mode: BeatMode.normal, isMainBeat: true), 1600);
      },
    );

    test('main beat falls back to subdivision pitch when accents disabled', () {
      expect(
        freq(mode: BeatMode.normal, isMainBeat: true, accentEnabled: false),
        800,
      );
    });
  });

  group('resolveClickGain', () {
    double gain(BeatMode mode, {bool isMainBeat = false, bool accents = true}) =>
        resolveClickGain(
          mode: mode,
          isMainBeat: isMainBeat,
          accentEnabled: accents,
          subdivisionGain: 1.5,
        );

    test('a subdivision carries the subdivision gain', () {
      expect(gain(BeatMode.normal), 1.5);
    });

    test('the main beat stays at 1, unless accents are off', () {
      expect(gain(BeatMode.normal, isMainBeat: true), 1);
      expect(gain(BeatMode.normal, isMainBeat: true, accents: false), 1.5);
    });

    test('a marked accent stays at 1 anywhere', () {
      expect(gain(BeatMode.accent), 1);
      expect(gain(BeatMode.accent, accents: false), 1);
    });
  });
}
