#ifndef FLUTTER_PLUGIN_SCREEN_READER_H_
#define FLUTTER_PLUGIN_SCREEN_READER_H_

// This must be included before many other Windows headers.
#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>

#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <queue>
#include <string>
#include <thread>

namespace keypress_simulator_windows {

// Looks at another app's window, taps it and draws a frame on top of it.
class ScreenReader {
 public:
  explicit ScreenReader(flutter::BinaryMessenger* messenger);
  ~ScreenReader();

  ScreenReader(const ScreenReader&) = delete;
  ScreenReader& operator=(const ScreenReader&) = delete;

 private:
  using Result = std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>;
  // What to answer, run on the platform thread.
  using Answer = std::function<void()>;

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Looking and tapping wait for other apps, so they stay off the platform
  // thread. One at a time, in order.
  void Enqueue(std::function<Answer()> job);
  void Work();

  static Answer Capture(const std::string& app, int width, Result result);
  static Answer Tap(const std::string& app, POINT point, Result result);

  void ShowHighlight(RECT rect);
  void HideHighlight();

  static LRESULT CALLBACK MessageProc(HWND hwnd, UINT message, WPARAM wparam,
                                      LPARAM lparam);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND messages_ = nullptr;
  HWND highlight_ = nullptr;

  std::mutex mutex_;
  std::condition_variable wake_;
  std::queue<std::function<Answer()>> jobs_;
  std::queue<Answer> answers_;
  bool stopping_ = false;
  std::thread worker_;
};

}  // namespace keypress_simulator_windows

#endif  // FLUTTER_PLUGIN_SCREEN_READER_H_
