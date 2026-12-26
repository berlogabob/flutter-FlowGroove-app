import 'package:package_info_plus/package_info_plus.dart';

import 'web_version_loader_export.dart';

/// Resolves the displayed app version string ("1.2.3+45"), with a last-resort
/// hardcoded fallback. Shared by the Profile and Settings screens.
Future<String> loadAppVersionString() async {
  try {
    final (version, buildNumber) = await _loadVersion();
    if (buildNumber.isNotEmpty && buildNumber != '1') {
      return '$version+$buildNumber';
    }
    return version;
  } catch (e) {
    return '0.13.1+146';
  }
}

/// The build number of the running app, or null when it is not known ("1" is
/// what a build without a number reports).
Future<int?> loadAppBuildNumber() async {
  try {
    final (_, buildNumber) = await _loadVersion();
    return buildNumber == '1' ? null : int.tryParse(buildNumber);
  } catch (_) {
    return null;
  }
}

/// Version and build number, preferring the web `version.json` (set at deploy
/// time) and falling back to `package_info_plus`.
Future<(String, String)> _loadVersion() async {
  String version = '';
  String buildNumber = '';

  // On web, try to load version from version.json directly.
  try {
    final webVersion = await loadVersionFromJson();
    version = webVersion['version'] ?? '';
    buildNumber = webVersion['buildNumber'] ?? '';
  } catch (_) {
    // Ignore web loader errors
  }

  // If the web loader didn't work, use package_info_plus.
  if (version.isEmpty || buildNumber.isEmpty) {
    final packageInfo = await PackageInfo.fromPlatform();
    if (version.isEmpty) version = packageInfo.version;
    if (buildNumber.isEmpty) buildNumber = packageInfo.buildNumber;
  }
  return (version, buildNumber);
}
