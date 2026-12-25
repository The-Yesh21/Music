import 'package:flutter/material.dart';

import '../theme/spotify_theme.dart';

class EchoDockItem {
  const EchoDockItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    this.isActive = false,
    this.badge,
    this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool isActive;
  final String? badge;
  final VoidCallback? onTap;
}

class EchoDock extends StatelessWidget {
  const EchoDock({super.key, required this.items, this.trailingItem});

  final List<EchoDockItem> items;
  final EchoDockItem? trailingItem;

  @override
  Widget build(BuildContext context) {
    final destinations = [...items, ?trailingItem];
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final active = destinations.indexWhere((item) => item.isActive);
    if (destinations.isEmpty) return const SizedBox.shrink();

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 556),
          child: Material(
            color: SpotifyColors.navBarBackground,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(21),
              side: BorderSide(color: SpotifyColors.divider),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final cell = bounds.maxWidth / destinations.length;
                  final indicator = (cell - 14).clamp(26.0, 66.0);
                  return Stack(
                    alignment: Alignment.topLeft,
                    children: [
                      if (active >= 0)
                        AnimatedPositionedDirectional(
                          duration: motion,
                          curve: Curves.easeOutCubic,
                          start: cell * active + (cell - indicator) / 2,
                          top: 2,
                          child: Container(
                            width: indicator,
                            height: 30,
                            decoration: BoxDecoration(
                              color: SpotifyColors.accentSurface,
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                        ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final item in destinations)
                            Expanded(
                              child: _DockDestination(
                                item: item,
                                motion: motion,
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockDestination extends StatefulWidget {
  const _DockDestination({required this.item, required this.motion});
  final EchoDockItem item;
  final Duration motion;

  @override
  State<_DockDestination> createState() => _DockDestinationState();
}

class _DockDestinationState extends State<_DockDestination> {
  bool pressed = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final color = item.isActive
        ? SpotifyColors.orangeAccent
        : SpotifyColors.textSecondary;
    return Semantics(
      button: true,
      selected: item.isActive,
      child: Tooltip(
        message: item.label == 'Shuffle' ? 'Shuffle Mix' : item.label,
        excludeFromSemantics: true,
        child: InkWell(
          onTap: item.onTap,
          onHighlightChanged: (value) => setState(() => pressed = value),
          borderRadius: BorderRadius.circular(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: AnimatedScale(
              scale: pressed ? .96 : 1,
              duration: widget.motion == Duration.zero
                  ? Duration.zero
                  : const Duration(milliseconds: 120),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 33,
                    child: Center(
                      child: Badge(
                        isLabelVisible: item.badge != null,
                        label: Text(item.badge ?? ''),
                        backgroundColor: SpotifyColors.accentFill,
                        textColor: SpotifyColors.onFill,
                        child: Icon(
                          item.isActive ? item.activeIcon : item.icon,
                          color: color,
                          size: 21,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.15,
                      color: color,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
