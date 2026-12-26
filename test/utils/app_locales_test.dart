import 'package:flowgroove/utils/app_locales.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// The app's locale setup (main.dart) on a phone set to [device].
Future<BuildContext> _pump(WidgetTester tester, Locale device) async {
  tester.platformDispatcher.localesTestValue = [device];
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  await tester.pumpWidget(
    const MaterialApp(
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: appSupportedLocales,
      localeListResolutionCallback: resolveAppLocale,
      home: Scaffold(),
    ),
  );
  await tester.pumpAndSettle();
  return tester.element(find.byType(Scaffold));
}

void main() {
  for (final (device, firstDay, date, shown) in [
    // Portugal: not an English country, so British order and Monday.
    (const Locale('pt', 'PT'), 1, '25/12/2026', '25 Dec 2026'),
    (const Locale('en', 'US'), 0, '12/25/2026', 'Dec 25, 2026'),
  ]) {
    testWidgets('a $device phone gets its week and date order', (tester) async {
      final context = await _pump(tester, device);
      final words = MaterialLocalizations.of(context);
      final day = DateTime(2026, 12, 25);
      expect(words.firstDayOfWeekIndex, firstDay);
      expect(words.formatCompactDate(day), date);
      // Words stay English, and the app's own dates have their symbols.
      expect(words.cancelButtonLabel, 'Cancel');
      expect(
        DateFormat.yMMMd(Localizations.localeOf(context).toString())
            .format(day),
        shown,
      );
    });
  }
}
