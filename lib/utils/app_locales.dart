import 'dart:ui' show Locale;

/// The app's words are English only. These variants differ in how dates and
/// times are picked: first day of the week and day/month order.
const appSupportedLocales = [
  Locale('en', 'GB'),
  Locale('en', 'US'),
  Locale('en', 'AU'),
  Locale('en', 'CA'),
  Locale('en', 'NZ'),
  Locale('en', 'IE'),
  Locale('en', 'IN'),
  Locale('en', 'ZA'),
];

/// The English variant of the phone's country, whatever its language.
/// Countries without one get the British conventions.
Locale resolveAppLocale(List<Locale>? device, Iterable<Locale> supported) {
  final country = device?.firstOrNull?.countryCode;
  return supported.firstWhere(
    (locale) => locale.countryCode == country,
    orElse: () => const Locale('en', 'GB'),
  );
}
