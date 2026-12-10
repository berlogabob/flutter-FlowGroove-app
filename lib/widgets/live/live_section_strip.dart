import 'package:material_ui/material_ui.dart';

import '../../models/section.dart';
import '../../models/section_span.dart';
import '../../theme/mono_pulse_theme.dart';

class LiveSectionStrip extends StatelessWidget {
  const LiveSectionStrip({
    required this.spans,
    required this.sections,
    required this.currentSectionId,
    super.key,
  });

  final List<SectionSpan> spans;
  final List<Section> sections;
  final String? currentSectionId;

  @override
  Widget build(BuildContext context) {
    final sectionsById = {for (final section in sections) section.id: section};

    return SizedBox(
      height: MonoPulseSpacing.xxxl,
      child: Row(
        children: [
          for (final span in spans)
            if (span.bars > 0)
              Expanded(
                flex: span.bars,
                child: Builder(
                  builder: (context) {
                    final section = sectionsById[span.sectionId];
                    final name = section?.name.trim() ?? '';
                    final color = section?.color ?? MonoPulseColors.accentOrange;
                    final playing = span.sectionId == currentSectionId;
                    return Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.35),
                        border: Border.all(
                          color: playing
                              ? MonoPulseColors.accentOrange
                              : MonoPulseColors.transparent,
                          width: MonoPulseBorder.default_ * 2,
                        ),
                      ),
                      child: Text(
                        name.isEmpty ? '' : name.characters.first.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: MonoPulseTypography.labelMedium.copyWith(
                          color: context.mp.textPrimary,
                        ),
                      ),
                    );
                  },
                ),
              ),
        ],
      ),
    );
  }
}
