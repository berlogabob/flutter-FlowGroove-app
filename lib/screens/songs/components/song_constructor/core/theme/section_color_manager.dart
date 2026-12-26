import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../../models/section.dart';
import 'app_colors.dart';

/// Manages color assignment for song sections.
///
/// This utility class centralizes all color-related logic for sections,
/// providing consistent color handling across the application. Every instance
/// reads the same device-local choices ([Section.nameColors]).
class SectionColorManager {
  static const _prefsKey = 'app.section_colors';

  /// Reads the stored choices. Call once before the first frame. Anything
  /// unreadable is ignored.
  static Future<void> load() async {
    final colors = <String, int>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = jsonDecode(prefs.getString(_prefsKey) ?? '{}');
      if (stored is Map) {
        for (final MapEntry(:key, :value) in stored.entries) {
          if (key is String && value is int) colors[key] = value;
        }
      }
    } catch (e) {
      debugPrint('Section colors not loaded: $e');
    }
    Section.nameColors.value = colors;
  }

  /// Stores [color] for every section called [name] that has no color of its
  /// own. Returns false, changing nothing, when it cannot be saved.
  Future<bool> setColorForName(String name, Color color) async {
    final colors = {...Section.nameColors.value, name: color.toARGB32()};
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_prefsKey, jsonEncode(colors))) return false;
    } catch (e) {
      debugPrint('Section color not saved: $e');
      return false;
    }
    Section.nameColors.value = colors;
    return true;
  }

  /// Get color for a section (custom or auto-assigned).
  Color getColorForSection(Section section) => section.color;

  /// Get color for a section name (used in picker).
  Color getColorForName(String name) => Section.colorForName(name);

  /// Get suggested colors for a section type.
  List<Color> getSuggestedColors(String sectionName) {
    return SectionColorPalette.getSuggestedColors(sectionName);
  }

  /// Get all section colors from MonoPulse theme.
  List<Color> getThemeColors() {
    return SectionColorPalette.sectionColors;
  }

  /// Get section colors (same as theme colors - using MonoPulse system).
  List<Color> getPaletteColors() {
    return SectionColorPalette.sectionColors;
  }
}

/// Extension method to get color from Section directly.
extension SectionColorExtension on Section {
  /// Get the color for this section using the color manager.
  Color get color => SectionColorManager().getColorForSection(this);

  /// Get contrasting text color for this section's background.
  Color get contrastingTextColor {
    return SectionColorPalette.getContrastingTextColor(color);
  }
}
