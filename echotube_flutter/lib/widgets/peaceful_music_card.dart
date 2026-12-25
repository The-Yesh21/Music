import 'package:flutter/material.dart';

import '../theme/spotify_theme.dart';
import 'soundscape.dart';

class PeacefulMusicCard extends StatelessWidget {
  const PeacefulMusicCard({
    super.key,
    required this.animate,
    required this.onTap,
    this.title = 'Peaceful Music',
    this.subtitle = 'Essential Classics',
    this.external = false,
  });
  final bool animate;
  final VoidCallback onTap;
  final String title;
  final String subtitle;
  final bool external;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context) || !animate;
    return Material(
      color: const Color(0xFF0D293B),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: TweenAnimationBuilder<double>(
              duration: reduced
                  ? Duration.zero
                  : const Duration(milliseconds: 850),
              tween: Tween(begin: reduced ? 1 : 1.1, end: 1),
              curve: Curves.easeOutCubic,
              builder: (_, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: const Soundscape(
                accent: SpotifyColors.mint,
                identity: 'Classics',
              ),
            ),
          ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Color(0xFF0A2132),
                    Color(0xCF0C2334),
                    Color(0x110D2032),
                  ],
                  stops: [0, .54, .95],
                ),
              ),
            ),
          ),
          InkWell(
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 18,
                vertical: external ? 26 : 18,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.5,
                            fontSize: external ? 24 : 20,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            color: Color(0xFFDAFCFC),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  CircleAvatar(
                    backgroundColor: const Color(0x66061420),
                    radius: 17,
                    child: Icon(
                      external
                          ? Icons.open_in_new_rounded
                          : Icons.arrow_forward_rounded,
                      color: Colors.white,
                      size: 19,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
