import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/services/assistant_screen.dart';

/// The questions the assistant suggests when opened from [screen]: ones that
/// fit what that screen is for. Null for a screen without its own, which gets
/// the general examples.
List<String>? assistantSuggestionsFor(AppLocalizations l, AssistantScreenId screen) => switch (screen) {
  AssistantScreenId.ride => [l.assistantSuggestRide1, l.assistantSuggestRide2, l.assistantSuggestRide3],
  AssistantScreenId.devices => [l.assistantSuggestDevices1, l.assistantSuggestDevices2, l.assistantSuggestDevices3],
  AssistantScreenId.activity => [l.assistantSuggestActivity1, l.assistantSuggestActivity2],
  AssistantScreenId.settings => [l.assistantSuggestSettings1, l.assistantSuggestSettings2, l.assistantSuggestSettings3],
  AssistantScreenId.trainerDetails => [
    l.assistantSuggestTrainerDetails1,
    l.assistantSuggestTrainerDetails2,
    l.assistantSuggestTrainerDetails3,
  ],
  AssistantScreenId.deviceDetails => [
    l.assistantSuggestDeviceDetails1,
    l.assistantSuggestDeviceDetails2,
    l.assistantSuggestDeviceDetails3,
  ],
  AssistantScreenId.buttonEdit => [
    l.assistantSuggestButtonEdit1,
    l.assistantSuggestButtonEdit2,
    l.assistantSuggestButtonEdit3,
  ],
  AssistantScreenId.trainerConnection => [
    l.assistantSuggestTrainerConnection1,
    l.assistantSuggestTrainerConnection2,
    l.assistantSuggestTrainerConnection3,
  ],
  AssistantScreenId.networkCheck => [l.assistantSuggestNetworkCheck1, l.assistantSuggestNetworkCheck2],
  AssistantScreenId.virtualShifting => [
    l.assistantSuggestVirtualShifting1,
    l.assistantSuggestVirtualShifting2,
    l.assistantSuggestVirtualShifting3,
  ],
  AssistantScreenId.zoneMode => null,
};
