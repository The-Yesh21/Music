/// Centralized tunable constants for the EchoTube recommendation engine.
class RecommendationConfig {
  const RecommendationConfig({
    this.eventDecayPerDay = 0.05,
    this.transitionDecayPerDay = 0.02,
    this.transitionHardSkipFactor = 0.7,
    this.manualIntentMultiplier = 1.15,
    this.manualTransitionDelta = 1.3,
    this.autoTransitionDelta = 1.0,
    this.hardSkipThresholdMs = 15000,
    this.hardSkipRatioThreshold = 0.25,
    this.softSkipRatioThreshold = 0.45,
    this.fullPlayRatioThreshold = 0.85,
    this.hardSkipScore = -1.0,
    this.softSkipScore = -0.35,
    this.partialListenScore = 0.30,
    this.fullPlayScore = 1.0,
    this.repeatScore = 1.5,
    this.legacyNeutralScore = 0.25,
    this.minAffinity = -3.0,
    this.maxAffinity = 5.0,
    this.likedAffinityBoost = 0.6,
    this.negativeLongProfileDamping = 0.5,
    this.sessionTimeoutMs = 30 * 60 * 1000,
    this.sessionWindowSize = 5,
    this.sessionRecencyWeights = const [1.0, 0.8, 0.6, 0.45, 0.3],
    this.sessionHardSkipPenaltyWeight = 0.35,
    this.moodFeatureWeight = 1.3,
    this.genreFeatureWeight = 1.1,
    this.artistFeatureWeight = 1.0,
    this.categoryFeatureWeight = 0.6,
    this.idfStrength = 0.25,
    this.primaryCooldownMs = 2 * 60 * 60 * 1000,
    this.fallbackCooldownMs = 30 * 60 * 1000,
    this.transitionSaturation = 2.0,
    this.ucbDivisor = 2.5,
    this.newUnplayedUcbBonus = 0.12,
    this.likedScoreBoost = 0.08,
    this.coldStartEventThreshold = 5,
    this.coldStartJitter = 0.05,
    this.tieBreakJitter = 0.015,
    this.mmrCandidatePoolSize = 80,
    this.mmrLambda = 0.75,
    this.mmrLookbackWindow = 3,
    this.backToBackArtistPenalty = 0.35,
    this.recentArtistPenalty = 0.15,
    this.normalLongWeight = 0.34,
    this.normalSessionWeight = 0.30,
    this.normalDayPhaseWeight = 0.14,
    this.normalTransitionWeight = 0.12,
    this.normalUcbWeight = 0.10,
    this.freshLongWeight = 0.54,
    this.freshDayPhaseWeight = 0.24,
    this.freshTransitionWeight = 0.12,
    this.freshUcbWeight = 0.10,
  });

  static const RecommendationConfig defaults = RecommendationConfig();

  final double eventDecayPerDay;
  final double transitionDecayPerDay;
  final double transitionHardSkipFactor;
  final double manualIntentMultiplier;
  final double manualTransitionDelta;
  final double autoTransitionDelta;

  final int hardSkipThresholdMs;
  final double hardSkipRatioThreshold;
  final double softSkipRatioThreshold;
  final double fullPlayRatioThreshold;

  final double hardSkipScore;
  final double softSkipScore;
  final double partialListenScore;
  final double fullPlayScore;
  final double repeatScore;
  final double legacyNeutralScore;

  final double minAffinity;
  final double maxAffinity;
  final double likedAffinityBoost;
  final double negativeLongProfileDamping;

  final int sessionTimeoutMs;
  final int sessionWindowSize;
  final List<double> sessionRecencyWeights;
  final double sessionHardSkipPenaltyWeight;

  final double moodFeatureWeight;
  final double genreFeatureWeight;
  final double artistFeatureWeight;
  final double categoryFeatureWeight;
  final double idfStrength;

  final int primaryCooldownMs;
  final int fallbackCooldownMs;
  final double transitionSaturation;
  final double ucbDivisor;
  final double newUnplayedUcbBonus;
  final double likedScoreBoost;
  final int coldStartEventThreshold;
  final double coldStartJitter;
  final double tieBreakJitter;

  final int mmrCandidatePoolSize;
  final double mmrLambda;
  final int mmrLookbackWindow;
  final double backToBackArtistPenalty;
  final double recentArtistPenalty;

  final double normalLongWeight;
  final double normalSessionWeight;
  final double normalDayPhaseWeight;
  final double normalTransitionWeight;
  final double normalUcbWeight;

  final double freshLongWeight;
  final double freshDayPhaseWeight;
  final double freshTransitionWeight;
  final double freshUcbWeight;
}
