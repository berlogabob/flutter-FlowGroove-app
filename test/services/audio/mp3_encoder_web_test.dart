import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The encoder is web only and its types are not checked by the JavaScript
// compiler, so this compares the declarations with the vendored library.
void main() {
  test('the MP3 encoder declares the byte type the library returns', () {
    final library = File('web/vendor/lamejs.iife.js').readAsStringSync();
    final dart = File('lib/services/audio/mp3_encoder_web.dart')
        .readAsStringSync();

    expect(library, contains('return new Int8Array(d.subarray(0,x))'));
    expect(
      dart,
      contains('external JSInt8Array encodeBuffer(JSInt16Array samples);'),
    );
    expect(dart, contains('external JSInt8Array flush();'));
  });
}
