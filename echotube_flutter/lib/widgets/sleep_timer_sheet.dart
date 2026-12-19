import 'package:flutter/material.dart';

import '../services/sleep_timer_service.dart';
import '../state/app_controller.dart';
import '../theme/spotify_theme.dart';

Future<void> showSleepTimerSheet(
  BuildContext context,
  AppController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: SpotifyColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _SleepTimerSheet(sleepTimer: controller.sleepTimer),
  );
}

class _SleepTimerSheet extends StatefulWidget {
  const _SleepTimerSheet({required this.sleepTimer});

  final SleepTimerService sleepTimer;

  @override
  State<_SleepTimerSheet> createState() => _SleepTimerSheetState();
}

class _SleepTimerSheetState extends State<_SleepTimerSheet>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.sleepTimer.refreshUsageAccessAndWindow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.sleepTimer.refreshUsageAccessAndWindow();
    }
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 86400);
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    if (mins == 0) return '${secs}s';
    return '${mins}m ${secs.toString().padLeft(2, '0')}s';
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.sleepTimer;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
        child: ListenableBuilder(
          listenable: service,
          builder: (context, _) {
            final snap = service.snapshot;
            final windowLabel = snap.sleepWindow.formatLabel();

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color:
                          SpotifyColors.textSecondary.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Icon(
                      Icons.bedtime_rounded,
                      color: snap.isActive
                          ? SpotifyColors.orangeAccent
                          : SpotifyColors.textSecondary,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Smart Sleep Timer',
                        style: TextStyle(
                          color: SpotifyColors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (snap.isActive)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: SpotifyColors.orangeAccent
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          snap.isFadingOut
                              ? 'Fading Out'
                              : snap.shortBadge.isNotEmpty
                                  ? snap.shortBadge
                                  : snap.mode.label,
                          style: TextStyle(
                            color: SpotifyColors.orangeAccent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _subtitleFor(snap, windowLabel),
                  style: TextStyle(
                    color: SpotifyColors.textSecondary,
                    fontSize: 12.5,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 16),
                // Mode selector
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: SpotifyColors.elevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: SpotifyColors.divider),
                  ),
                  child: Row(
                    children: SleepTimerMode.values.map((mode) {
                      final selected = snap.mode == mode;
                      return Expanded(
                        child: InkWell(
                          onTap: () => service.setMode(mode),
                          borderRadius: BorderRadius.circular(9),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            decoration: BoxDecoration(
                              color: selected
                                  ? SpotifyColors.orangeAccent
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Text(
                              mode.label,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: selected
                                    ? const Color(0xFF0E0D0C)
                                    : SpotifyColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'STOP AFTER SCREEN-OFF INACTIVITY',
                  style: TextStyle(
                    color: SpotifyColors.textSecondary,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.9,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: SleepTimerService.selectableMinutes.map((mins) {
                    final selected = snap.timeoutMinutes == mins;
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: mins == SleepTimerService.selectableMinutes.last
                              ? 0
                              : 8,
                        ),
                        child: InkWell(
                          onTap: () => service.setTimeoutMinutes(mins),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            decoration: BoxDecoration(
                              color: selected
                                  ? SpotifyColors.orangeAccent
                                      .withValues(alpha: 0.16)
                                  : SpotifyColors.elevated,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: selected
                                    ? SpotifyColors.orangeAccent
                                        .withValues(alpha: 0.75)
                                    : SpotifyColors.divider,
                              ),
                            ),
                            child: Text(
                              '$mins min',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: selected
                                    ? SpotifyColors.orangeAccent
                                    : SpotifyColors.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                if (snap.isFadingOut || snap.remaining != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color:
                          SpotifyColors.orangeAccent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color:
                            SpotifyColors.orangeAccent.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          snap.isFadingOut
                              ? Icons.volume_down_rounded
                              : Icons.timer_outlined,
                          size: 18,
                          color: SpotifyColors.orangeAccent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            snap.isFadingOut
                                ? 'Gently fading volume down…'
                                : snap.mode == SleepTimerMode.manual
                                    ? 'Pauses in ${_formatDuration(snap.remaining!)}'
                                    : 'Screen off — pauses in ${_formatDuration(snap.remaining!)}',
                            style: TextStyle(
                              color: SpotifyColors.textPrimary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (snap.mode == SleepTimerMode.manual)
                          TextButton(
                            onPressed: () =>
                                service.extendManualTimer(extraMinutes: 5),
                            style: TextButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              '+5m',
                              style: TextStyle(
                                color: SpotifyColors.orangeAccent,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        TextButton(
                          onPressed: service.cancelFadeOrPause,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            'Reset',
                            style: TextStyle(
                              color: SpotifyColors.textSecondary,
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                // Usage Access / Bedtime Tracking Card
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: SpotifyColors.elevated,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: SpotifyColors.divider),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            snap.hasUsageAccess
                                ? Icons.verified_user_rounded
                                : Icons.insights_rounded,
                            size: 18,
                            color: snap.hasUsageAccess
                                ? SpotifyColors.spotifyGreen
                                : SpotifyColors.orangeAccent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              snap.hasUsageAccess
                                  ? 'Bedtime Tracking Enabled'
                                  : 'Enable Bedtime Tracking',
                              style: TextStyle(
                                color: SpotifyColors.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: service.refreshUsageAccessAndWindow,
                            icon: Icon(
                              Icons.refresh_rounded,
                              size: 18,
                              color: SpotifyColors.textSecondary,
                            ),
                            tooltip: 'Refresh sleep window',
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        snap.hasUsageAccess
                            ? (snap.sleepWindow.isInferred
                                ? 'Window: $windowLabel (learned from ${snap.sleepWindow.sampleNights} night${snap.sleepWindow.sampleNights == 1 ? '' : 's'}). Playback fades out over 20s if your phone stays dark & locked.'
                                : 'Usage Access granted. Using default $windowLabel until more sleep nights are recorded.')
                            : 'Android Digital Wellbeing has no public API, so grant Usage Access to let EchoTube learn your sleep window. Until then, Smart Auto uses $windowLabel.',
                        style: TextStyle(
                          color: SpotifyColors.textSecondary,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                      if (!snap.hasUsageAccess) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: service.openUsageAccessSettings,
                            icon: Icon(
                              Icons.settings_outlined,
                              size: 16,
                              color: SpotifyColors.orangeAccent,
                            ),
                            label: Text(
                              'Allow Usage Access',
                              style: TextStyle(
                                color: SpotifyColors.orangeAccent,
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: BorderSide(
                                color: SpotifyColors.orangeAccent
                                    .withValues(alpha: 0.65),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              padding:
                                  const EdgeInsets.symmetric(vertical: 10),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (snap.statusMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    snap.statusMessage!,
                    style: TextStyle(
                      color: SpotifyColors.textSecondary,
                      fontSize: 11.5,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  String _subtitleFor(SleepTimerSnapshot snap, String windowLabel) {
    return switch (snap.mode) {
      SleepTimerMode.off =>
        'Music keeps playing until you stop it manually.',
      SleepTimerMode.smartAuto => snap.inSleepWindow
          ? 'In sleep window ($windowLabel). Keeps playing while active, fades out after ${snap.timeoutMinutes}m with the screen off.'
          : 'Waiting for sleep window ($windowLabel). Waking the phone always resets the timer.',
      SleepTimerMode.manual =>
        'Fades out gently over 20s and pauses after ${snap.timeoutMinutes} minutes.',
    };
  }
}
