import '../emulation_profile.dart';
import 'elite_profiles.dart';
import 'misc_profiles.dart';
import 'muov_profiles.dart';
import 'stages_profiles.dart';
import 'tacx_profiles.dart';
import 'wahoo_profiles.dart';
import 'zwift_profiles.dart';

/// Every device the debug "Emulate device" menu can add: controllers first,
/// then steering, then accessories.
List<EmulationProfile> get allEmulationProfiles => [
      zwiftClickProfile,
      zwiftClickV2LeftProfile,
      zwiftClickV2RightProfile,
      zwiftPlayLeftProfile,
      zwiftPlayRightProfile,
      zwiftPlayFw2Profile,
      zwiftRideProfile,
      eliteSquareProfile,
      wahooKickrBikeShiftProfile,
      wahooKickrBikeProfile,
      stagesSmartBikeProfile,
      tacxNeoBikeProfile,
      tacxNeo2TProfile,
      muovBikeProfile,
      cycplusBc2Profile,
      thinkRiderVs200Profile,
      sramAxsProfile,
      openBikeControlProfile,
      shimanoDi2Profile,
      eliteSterzoProfile,
      eliteRizerProfile,
      tacxAlpineProfile,
      wahooKickrClimbProfile,
      wahooKickrHeadwindProfile,
      heartRateStrapProfile,
      cadenceSensorProfile,
      powerMeterProfile,
    ];
