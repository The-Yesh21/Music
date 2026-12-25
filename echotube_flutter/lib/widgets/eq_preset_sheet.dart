import 'package:flutter/material.dart';

import '../services/audio_dsp_service.dart';
import '../state/app_controller.dart';
import '../theme/spotify_theme.dart';

Future<void> showEqPresetSheet(BuildContext context, AppController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: SpotifyColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => _EqPresetSheet(dsp: controller.audioHandler.dsp),
  );
}

class _EqPresetSheet extends StatelessWidget {
  const _EqPresetSheet({required this.dsp});

  final AudioDspService dsp;

  static String _formatHz(double hz) {
    if (hz >= 1000) {
      final k = hz / 1000;
      return k == k.roundToDouble()
          ? '${k.toInt()}k'
          : '${k.toStringAsFixed(1)}k';
    }
    return '${hz.round()}Hz';
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
        child: ValueListenableBuilder<EqPreset>(
          valueListenable: dsp.presetNotifier,
          builder: (context, activePreset, _) {
            return ValueListenableBuilder<bool>(
              valueListenable: dsp.loudnessNormNotifier,
              builder: (context, loudnessOn, _) {
                return ValueListenableBuilder<
                  List<({double centerHz, double gainDb})>
                >(
                  valueListenable: dsp.activeBandsNotifier,
                  builder: (context, bands, _) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: SpotifyColors.textSecondary.withValues(
                                alpha: 0.4,
                              ),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Icon(
                              Icons.graphic_eq_rounded,
                              color: SpotifyColors.accent,
                              size: 22,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Audio & Vocal Studio',
                                style: TextStyle(
                                  color: SpotifyColors.textPrimary,
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (MediaQuery.textScalerOf(context).scale(14) <
                                    19 &&
                                MediaQuery.sizeOf(context).width >= 360)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: SpotifyColors.elevated,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  activePreset.shortLabel,
                                  style: TextStyle(
                                    color: SpotifyColors.accent,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          activePreset.subtitle,
                          style: TextStyle(
                            color: SpotifyColors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: SpotifyColors.elevated,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: SpotifyColors.divider),
                          ),
                          child: Wrap(
                            alignment: WrapAlignment.spaceEvenly,
                            spacing: 10,
                            runSpacing: 12,
                            children: bands.map((band) {
                              final normalized = ((band.gainDb + 6.0) / 12.0)
                                  .clamp(0.1, 1.0);
                              final isVocalBand =
                                  band.centerHz >= 900 && band.centerHz <= 4500;
                              final barColor = activePreset == EqPreset.flat
                                  ? SpotifyColors.textSecondary.withValues(
                                      alpha: 0.4,
                                    )
                                  : isVocalBand
                                  ? SpotifyColors.accent
                                  : SpotifyColors.textPrimary.withValues(
                                      alpha: 0.8,
                                    );
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${band.gainDb >= 0 ? '+' : ''}${band.gainDb.toStringAsFixed(1)}',
                                    style: TextStyle(
                                      color: SpotifyColors.textSecondary,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    width: 12,
                                    height: 54,
                                    alignment: Alignment.bottomCenter,
                                    decoration: BoxDecoration(
                                      color: SpotifyColors.surface,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 220,
                                      ),
                                      width: 12,
                                      height: 54 * normalized,
                                      decoration: BoxDecoration(
                                        color: barColor,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _formatHz(band.centerHz),
                                    style: TextStyle(
                                      color: isVocalBand
                                          ? SpotifyColors.accent
                                          : SpotifyColors.textSecondary,
                                      fontSize: 10.5,
                                      fontWeight: isVocalBand
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ],
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: EqPreset.values.map((preset) {
                            final selected = preset == activePreset;
                            return ChoiceChip(
                              label: Text(preset.label),
                              selected: selected,
                              selectedColor: SpotifyColors.accent.withValues(
                                alpha: 0.22,
                              ),
                              backgroundColor: SpotifyColors.elevated,
                              side: BorderSide(
                                color: selected
                                    ? SpotifyColors.accent
                                    : SpotifyColors.divider,
                              ),
                              labelStyle: TextStyle(
                                color: selected
                                    ? SpotifyColors.accent
                                    : SpotifyColors.textPrimary,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                fontSize: 12.5,
                              ),
                              onSelected: (_) => dsp.setPreset(preset),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 12),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          activeThumbColor: SpotifyColors.accent,
                          title: Text(
                            'Loudness Normalization',
                            style: TextStyle(
                              color: SpotifyColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            'Applies native studio gain so quiet & loud tracks match',
                            style: TextStyle(
                              color: SpotifyColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          value: loudnessOn,
                          onChanged: dsp.setLoudnessNormalization,
                        ),
                      ],
                    );
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }
}
