/// The code the web app really uses. Run by hand:
///   flutter test --platform chrome test/config/web_config_browser_test.dart
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flowgroove/services/api/web_config.web.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => globalContext.delete('env'.toJS));

  test('reads window.env', () {
    final values = JSObject()..setProperty('FIREBASE_API_KEY'.toJS, 'abc'.toJS);
    globalContext.setProperty('env'.toJS, values);

    expect(getWebConfig('FIREBASE_API_KEY'), 'abc');
    expect(hasWebConfig(), isTrue);
    expect(hasWebConfigKey('FIREBASE_API_KEY'), isTrue);
    expect(getWebConfig('MISSING'), '');
    expect(hasWebConfigKey('MISSING'), isFalse);
  });

  test('without window.env everything is empty', () {
    expect(getWebConfig('FIREBASE_API_KEY'), '');
    expect(hasWebConfig(), isFalse);
  });
}
