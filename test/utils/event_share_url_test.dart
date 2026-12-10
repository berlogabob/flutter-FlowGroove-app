import 'package:flowgroove/utils/event_share_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('builds the canonical event link', () {
    expect(eventShareUrl('abc.def'), 'https://flowgroove.app/event#t=abc.def');
  });

  test('encodes unsafe token characters', () {
    expect(eventShareUrl('a b&c'), contains('t=a+b%26c'));
  });
}
