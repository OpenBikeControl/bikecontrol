#ifndef FLUTTER_PLUGIN_APP_SWITCHER_H_
#define FLUTTER_PLUGIN_APP_SWITCHER_H_

#include <flutter/encodable_value.h>
#include <flutter/method_result.h>

#include <memory>

namespace keypress_simulator_windows {

// Brings the trainer app to the front or, when it already is, the app used
// before it.
void SwitchApp(
    const flutter::EncodableMap& args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

// Answers whether the trainer app ("target"), this app ("self") or another
// app ("other") is in front.
void FrontApp(
    const flutter::EncodableMap& args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

}  // namespace keypress_simulator_windows

#endif  // FLUTTER_PLUGIN_APP_SWITCHER_H_
