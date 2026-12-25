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
    this.notFeelingThisSignalScore = -1.2,
    this.notFeelingThisPenaltyWeight = 0.55,
    this.moodFeatureWeight = 1.3,
    this.genreFeatureWeight = 1.1,
    this.artistFeatureWeight = 1.0,
    this.categoryFeatureWeight = 0.6,
    this.artistInferredWeightScale = 0.65,
    this.categoryInferredWeightScale = 0.35,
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
    this.energyJumpPenaltyWeight = 0.18,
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
  final double notFeelingThisSignalScore;
  final double notFeelingThisPenaltyWeight;

  final double moodFeatureWeight;
  final double genreFeatureWeight;
  final double artistFeatureWeight;
  final double categoryFeatureWeight;
  final double artistInferredWeightScale;
  final double categoryInferredWeightScale;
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
  final double energyJumpPenaltyWeight;

  final double normalLongWeight;
  final double normalSessionWeight;
  final double normalDayPhaseWeight;
  final double normalTransitionWeight;
  final double normalUcbWeight;

  final double freshLongWeight;
  final double freshDayPhaseWeight;
  final double freshTransitionWeight;
  final double freshUcbWeight;

  /// Returns a modified copy for live tuning in the Debug Inspector.
  RecommendationConfig copyWith({
    double? eventDecayPerDay,
    double? transitionDecayPerDay,
    double? transitionHardSkipFactor,
    double? manualIntentMultiplier,
    double? manualTransitionDelta,
    double? autoTransitionDelta,
    int? hardSkipThresholdMs,
    double? hardSkipRatioThreshold,
    double? softSkipRatioThreshold,
    double? fullPlayRatioThreshold,
    double? hardSkipScore,
    double? softSkipScore,
    double? partialListenScore,
    double? fullPlayScore,
    double? repeatScore,
    double? legacyNeutralScore,
    double? minAffinity,
    double? maxAffinity,
    double? likedAffinityBoost,
    double? negativeLongProfileDamping,
    int? sessionTimeoutMs,
    int? sessionWindowSize,
    List<double>? sessionRecencyWeights,
    double? sessionHardSkipPenaltyWeight,
    double? notFeelingThisSignalScore,
    double? notFeelingThisPenaltyWeight,
    double? moodFeatureWeight,
    double? genreFeatureWeight,
    double? artistFeatureWeight,
    double? categoryFeatureWeight,
    double? artistInferredWeightScale,
    double? categoryInferredWeightScale,
    double? idfStrength,
    int? primaryCooldownMs,
    int? fallbackCooldownMs,
    double? transitionSaturation,
    double? ucbDivisor,
    double? newUnplayedUcbBonus,
    double? likedScoreBoost,
    int? coldStartEventThreshold,
    double? coldStartJitter,
    double? tieBreakJitter,
    int? mmrCandidatePoolSize,
    double? mmrLambda,
    int? mmrLookbackWindow,
    double? backToBackArtistPenalty,
    double? recentArtistPenalty,
    double? energyJumpPenaltyWeight,
    double? normalLongWeight,
    double? normalSessionWeight,
    double? normalDayPhaseWeight,
    double? normalTransitionWeight,
    double? normalUcbWeight,
    double? freshLongWeight,
    double? freshDayPhaseWeight,
    double? freshTransitionWeight,
    double? freshUcbWeight,
  }) {
    return RecommendationConfig(
      eventDecayPerDay: eventDecayPerDay ?? this.eventDecayPerDay,
      transitionDecayPerDay:
          transitionDecayPerDay ?? this.transitionDecayPerDay,
      transitionHardSkipFactor:
          transitionHardSkipFactor ?? this.transitionHardSkipFactor,
      manualIntentMultiplier:
          manualIntentMultiplier ?? this.manualIntentMultiplier,
      manualTransitionDelta:
          manualTransitionDelta ?? this.manualTransitionDelta,
      autoTransitionDelta: autoTransitionDelta ?? this.autoTransitionDelta,
      hardSkipThresholdMs: hardSkipThresholdMs ?? this.hardSkipThresholdMs,
      hardSkipRatioThreshold:
          hardSkipRatioThreshold ?? this.hardSkipRatioThreshold,
      softSkipRatioThreshold:
          softSkipRatioThreshold ?? this.softSkipRatioThreshold,
      fullPlayRatioThreshold:
          fullPlayRatioThreshold ?? this.fullPlayRatioThreshold,
      hardSkipScore: hardSkipScore ?? this.hardSkipScore,
      softSkipScore: softSkipScore ?? this.softSkipScore,
      partialListenScore: partialListenScore ?? this.partialListenScore,
      fullPlayScore: fullPlayScore ?? this.fullPlayScore,
      repeatScore: repeatScore ?? this.repeatScore,
      legacyNeutralScore: legacyNeutralScore ?? this.legacyNeutralScore,
      minAffinity: minAffinity ?? this.minAffinity,
      maxAffinity: maxAffinity ?? this.maxAffinity,
      likedAffinityBoost: likedAffinityBoost ?? this.likedAffinityBoost,
      negativeLongProfileDamping:
          negativeLongProfileDamping ?? this.negativeLongProfileDamping,
      sessionTimeoutMs: sessionTimeoutMs ?? this.sessionTimeoutMs,
      sessionWindowSize: sessionWindowSize ?? this.sessionWindowSize,
      sessionRecencyWeights:
          sessionRecencyWeights ?? this.sessionRecencyWeights,
      sessionHardSkipPenaltyWeight:
          sessionHardSkipPenaltyWeight ?? this.sessionHardSkipPenaltyWeight,
      notFeelingThisSignalScore:
          notFeelingThisSignalScore ?? this.notFeelingThisSignalScore,
      notFeelingThisPenaltyWeight:
          notFeelingThisPenaltyWeight ?? this.notFeelingThisPenaltyWeight,
      moodFeatureWeight: moodFeatureWeight ?? this.moodFeatureWeight,
      genreFeatureWeight: genreFeatureWeight ?? this.genreFeatureWeight,
      artistFeatureWeight: artistFeatureWeight ?? this.artistFeatureWeight,
      categoryFeatureWeight:
          categoryFeatureWeight ?? this.categoryFeatureWeight,
      artistInferredWeightScale:
          artistInferredWeightScale ?? this.artistInferredWeightScale,
      categoryInferredWeightScale:
          categoryInferredWeightScale ?? this.categoryInferredWeightScale,
      idfStrength: idfStrength ?? this.idfStrength,
      primaryCooldownMs: primaryCooldownMs ?? this.primaryCooldownMs,
      fallbackCooldownMs: fallbackCooldownMs ?? this.fallbackCooldownMs,
      transitionSaturation: transitionSaturation ?? this.transitionSaturation,
      ucbDivisor: ucbDivisor ?? this.ucbDivisor,
      newUnplayedUcbBonus: newUnplayedUcbBonus ?? this.newUnplayedUcbBonus,
      likedScoreBoost: likedScoreBoost ?? this.likedScoreBoost,
      coldStartEventThreshold:
          coldStartEventThreshold ?? this.coldStartEventThreshold,
      coldStartJitter: coldStartJitter ?? this.coldStartJitter,
      tieBreakJitter: tieBreakJitter ?? this.tieBreakJitter,
      mmrCandidatePoolSize: mmrCandidatePoolSize ?? this.mmrCandidatePoolSize,
      mmrLambda: mmrLambda ?? this.mmrLambda,
      mmrLookbackWindow: mmrLookbackWindow ?? this.mmrLookbackWindow,
      backToBackArtistPenalty:
          backToBackArtistPenalty ?? this.backToBackArtistPenalty,
      recentArtistPenalty: recentArtistPenalty ?? this.recentArtistPenalty,
      energyJumpPenaltyWeight:
          energyJumpPenaltyWeight ?? this.energyJumpPenaltyWeight,
      normalLongWeight: normalLongWeight ?? this.normalLongWeight,
      normalSessionWeight: normalSessionWeight ?? this.normalSessionWeight,
      normalDayPhaseWeight: normalDayPhaseWeight ?? this.normalDayPhaseWeight,
      normalTransitionWeight:
          normalTransitionWeight ?? this.normalTransitionWeight,
      normalUcbWeight: normalUcbWeight ?? this.normalUcbWeight,
      freshLongWeight: freshLongWeight ?? this.freshLongWeight,
      freshDayPhaseWeight: freshDayPhaseWeight ?? this.freshDayPhaseWeight,
      freshTransitionWeight:
          freshTransitionWeight ?? this.freshTransitionWeight,
      freshUcbWeight: freshUcbWeight ?? this.freshUcbWeight,
    );
  }

  /// Serializes tunable weights and parameters to JSON for clipboard export.
  Map<String, Object> toJson() => {
        'wLong': normalLongWeight,
        'wSession': normalSessionWeight,
        'wDayPhase': normalDayPhaseWeight,
        'wTransition': normalTransitionWeight,
        'wUcb': normalUcbWeight,
        'likedBoost': likedScoreBoost,
        'mmrLambda': mmrLambda,
        'freshLongWeight': freshLongWeight,
        'freshDayPhaseWeight': freshDayPhaseWeight,
        'freshTransitionWeight': freshTransitionWeight,
        'freshUcbWeight': freshUcbWeight,
        'eventDecayPerDay': eventDecayPerDay,
        'transitionDecayPerDay': transitionDecayPerDay,
        'backToBackArtistPenalty': backToBackArtistPenalty,
        'recentArtistPenalty': recentArtistPenalty,
        'energyJumpPenaltyWeight': energyJumpPenaltyWeight,
        'artistInferredWeightScale': artistInferredWeightScale,
        'categoryInferredWeightScale': categoryInferredWeightScale,
        'notFeelingThisPenaltyWeight': notFeelingThisPenaltyWeight,
      };
}
