#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "screen_reader.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cwctype>
#include <optional>
#include <vector>

using flutter::EncodableMap;
using flutter::EncodableValue;

namespace keypress_simulator_windows {

namespace {

constexpr wchar_t kMessageClass[] = L"BikeControlScreenReader";
constexpr wchar_t kHighlightClass[] = L"BikeControlScreenReaderFrame";
constexpr UINT kAnswerReady = WM_APP + 1;

// PrintWindow: ask the compositor, so windows drawn by the graphics card are
// in the picture. Not declared by every SDK.
constexpr UINT kRenderFullContent = 0x00000002;

// The module this code is in: the plugin's DLL, not the app.
HINSTANCE ThisModule() {
  static const int kHere = 0;
  HMODULE module = nullptr;
  GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                         GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                     reinterpret_cast<LPCWSTR>(&kHere), &module);
  return module;
}

std::optional<double> Number(const EncodableMap& args, const char* key) {
  auto it = args.find(EncodableValue(key));
  if (it == args.end()) return std::nullopt;
  if (auto value = std::get_if<double>(&it->second)) return *value;
  if (auto value = std::get_if<int32_t>(&it->second)) return *value;
  return std::nullopt;
}

std::string Text(const EncodableMap& args, const char* key) {
  auto it = args.find(EncodableValue(key));
  if (it == args.end()) return "";
  auto value = std::get_if<std::string>(&it->second);
  return value ? *value : "";
}

// --- Finding the window ---

std::wstring Lower(std::wstring text) {
  std::transform(text.begin(), text.end(), text.begin(),
                 [](wchar_t c) { return static_cast<wchar_t>(towlower(c)); });
  return text;
}

DWORD ProcessOf(HWND hwnd) {
  DWORD process = 0;
  GetWindowThreadProcessId(hwnd, &process);
  return process;
}

std::wstring ProgramOf(HWND hwnd) {
  HANDLE process =
      OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, ProcessOf(hwnd));
  if (!process) return L"";
  wchar_t path[1024];
  DWORD size = static_cast<DWORD>(std::size(path));
  const BOOL known = QueryFullProcessImageNameW(process, 0, path, &size);
  CloseHandle(process);
  if (!known) return L"";
  std::wstring name(path, size);
  const size_t slash = name.find_last_of(L'\\');
  return Lower(slash == std::wstring::npos ? name : name.substr(slash + 1));
}

// What the window shows, without title bar and borders, in screen pixels.
RECT ContentOf(HWND hwnd) {
  RECT rect = {};
  GetClientRect(hwnd, &rect);
  POINT origin = {0, 0};
  ClientToScreen(hwnd, &origin);
  OffsetRect(&rect, origin.x, origin.y);
  return rect;
}

struct Search {
  std::wstring app;
  HWND found = nullptr;
  LONGLONG area = 0;
};

BOOL CALLBACK Consider(HWND hwnd, LPARAM lparam) {
  auto search = reinterpret_cast<Search*>(lparam);
  if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) return TRUE;
  // On another desktop, or a suspended store app.
  DWORD cloaked = 0;
  DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked));
  if (cloaked) return TRUE;
  const RECT rect = ContentOf(hwnd);
  const LONGLONG width = rect.right - rect.left;
  const LONGLONG height = rect.bottom - rect.top;
  if (width <= 300 || height <= 200 || width * height <= search->area) {
    return TRUE;
  }
  if (ProgramOf(hwnd).find(search->app) == std::wstring::npos) return TRUE;
  search->found = hwnd;
  search->area = width * height;
  return TRUE;
}

// The app's biggest window on screen.
HWND FindAppWindow(const std::string& app) {
  if (app.empty()) return nullptr;
  Search search;
  search.app = Lower(std::wstring(app.begin(), app.end()));
  EnumWindows(Consider, reinterpret_cast<LPARAM>(&search));
  return search.found;
}

// --- Looking ---

struct Share {
  int index;
  float weight;
};

// Which source pixels make up each target pixel, and how much of it.
std::vector<std::vector<Share>> Shares(int from, int to) {
  std::vector<std::vector<Share>> shares(to);
  const double step = static_cast<double>(from) / to;
  for (int i = 0; i < to; i++) {
    const double start = i * step;
    const double end = std::min<double>(start + step, from);
    for (int s = static_cast<int>(start); s < from && s < end; s++) {
      const double part =
          std::min<double>(end, s + 1.0) - std::max<double>(start, s);
      if (part > 0) {
        shares[i].push_back({s, static_cast<float>(part / (end - start))});
      }
    }
  }
  return shares;
}

// BGRA to a smaller RGBA picture, every source pixel counted.
std::vector<uint8_t> Scale(const uint8_t* bgra, int from_width, int from_height,
                           int width, int height) {
  const auto columns = Shares(from_width, width);
  const auto rows = Shares(from_height, height);
  std::vector<uint8_t> rgba(static_cast<size_t>(width) * height * 4);
  std::vector<float> line(static_cast<size_t>(width) * 3);
  for (int y = 0; y < height; y++) {
    std::fill(line.begin(), line.end(), 0.0f);
    for (const Share& row : rows[y]) {
      const uint8_t* source =
          bgra + static_cast<size_t>(row.index) * from_width * 4;
      for (int x = 0; x < width; x++) {
        float* out = &line[static_cast<size_t>(x) * 3];
        for (const Share& column : columns[x]) {
          const uint8_t* pixel = source + static_cast<size_t>(column.index) * 4;
          const float weight = row.weight * column.weight;
          out[0] += pixel[2] * weight;
          out[1] += pixel[1] * weight;
          out[2] += pixel[0] * weight;
        }
      }
    }
    uint8_t* target = &rgba[static_cast<size_t>(y) * width * 4];
    for (int x = 0; x < width; x++) {
      for (int c = 0; c < 3; c++) {
        target[x * 4 + c] = static_cast<uint8_t>(
            std::min(255.0f, line[static_cast<size_t>(x) * 3 + c] + 0.5f));
      }
      target[x * 4 + 3] = 255;
    }
  }
  return rgba;
}

// Empty when the system didn't deliver a picture.
std::vector<uint8_t> Photograph(HWND hwnd, int from_width, int from_height,
                                int width, int height) {
  std::vector<uint8_t> picture;
  HDC screen = GetDC(nullptr);
  if (!screen) return picture;
  HDC memory = CreateCompatibleDC(screen);
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = from_width;
  info.bmiHeader.biHeight = -from_height;  // top row first
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* pixels = nullptr;
  HBITMAP bitmap =
      CreateDIBSection(screen, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
  if (memory && bitmap) {
    HGDIOBJ before = SelectObject(memory, bitmap);
    if (PrintWindow(hwnd, memory, PW_CLIENTONLY | kRenderFullContent)) {
      GdiFlush();
      picture = Scale(static_cast<const uint8_t*>(pixels), from_width,
                      from_height, width, height);
    }
    SelectObject(memory, before);
  }
  if (bitmap) DeleteObject(bitmap);
  if (memory) DeleteDC(memory);
  ReleaseDC(nullptr, screen);
  return picture;
}

bool IsBlack(const std::vector<uint8_t>& rgba) {
  for (size_t i = 0; i < rgba.size(); i += 4) {
    if (rgba[i] > 4 || rgba[i + 1] > 4 || rgba[i + 2] > 4) return false;
  }
  return true;
}

// --- Tapping ---

// Whether a click at [point] reaches the app, not a window on top of it.
// Windows that let clicks through don't count.
bool Covers(POINT point, HWND target) {
  const HWND top = WindowFromPoint(point);
  return top && ProcessOf(top) == ProcessOf(target);
}

void BringToFront(HWND hwnd) {
  if (GetForegroundWindow() == hwnd) return;
  // Windows may refuse while the rider is in another app. The click then
  // brings the app forward itself.
  SetForegroundWindow(hwnd);
  for (int i = 0; i < 40 && GetForegroundWindow() != hwnd; i++) Sleep(5);
  Sleep(60);
}

bool Mouse(POINT point, DWORD flags) {
  const int left = GetSystemMetrics(SM_XVIRTUALSCREEN);
  const int top = GetSystemMetrics(SM_YVIRTUALSCREEN);
  const int width = GetSystemMetrics(SM_CXVIRTUALSCREEN);
  const int height = GetSystemMetrics(SM_CYVIRTUALSCREEN);
  INPUT input = {};
  input.type = INPUT_MOUSE;
  // The middle of the pixel, in 65536ths of all screens together.
  input.mi.dx = static_cast<LONG>((point.x - left + 0.5) * 65536 / width);
  input.mi.dy = static_cast<LONG>((point.y - top + 0.5) * 65536 / height);
  // Always says where: the rider may be moving the mouse right now.
  input.mi.dwFlags =
      flags | MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK;
  return SendInput(1, &input, sizeof(input)) == 1;
}

}  // namespace

ScreenReader::ScreenReader(flutter::BinaryMessenger* messenger) {
  WNDCLASSW messages = {};
  messages.lpfnWndProc = MessageProc;
  messages.hInstance = ThisModule();
  messages.lpszClassName = kMessageClass;
  RegisterClassW(&messages);
  messages_ = CreateWindowExW(0, kMessageClass, L"", 0, 0, 0, 0, 0,
                              HWND_MESSAGE, nullptr, ThisModule(), nullptr);
  SetWindowLongPtrW(messages_, GWLP_USERDATA,
                    reinterpret_cast<LONG_PTR>(this));

  WNDCLASSW highlight = {};
  highlight.lpfnWndProc = DefWindowProcW;
  highlight.hInstance = ThisModule();
  highlight.lpszClassName = kHighlightClass;
  RegisterClassW(&highlight);

  worker_ = std::thread([this] { Work(); });

  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "bikecontrol/screen_reader",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleMethodCall(call, std::move(result));
  });
}

ScreenReader::~ScreenReader() {
  channel_->SetMethodCallHandler(nullptr);
  {
    std::lock_guard<std::mutex> lock(mutex_);
    stopping_ = true;
  }
  wake_.notify_all();
  worker_.join();
  if (highlight_) DestroyWindow(highlight_);
  if (messages_) DestroyWindow(messages_);
  UnregisterClassW(kHighlightClass, ThisModule());
  UnregisterClassW(kMessageClass, ThisModule());
}

void ScreenReader::HandleMethodCall(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> unique_result) {
  Result result = std::move(unique_result);
  const std::string& method = call.method_name();
  static const EncodableMap kNone;
  const auto* given =
      call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
  const EncodableMap& args = given ? *given : kNone;
  const auto x = Number(args, "x");
  const auto y = Number(args, "y");

  if (method == "isSupported" || method == "hasPermission") {
    // Windows lets every app look at the others' windows.
    result->Success(EncodableValue(true));
  } else if (method == "requestPermission") {
    result->Success();
  } else if (method == "capture") {
    const int width =
        std::clamp(static_cast<int>(Number(args, "width").value_or(960)), 1, 4096);
    Enqueue([app = Text(args, "app"), width, result] {
      return Capture(app, width, result);
    });
  } else if (method == "tap") {
    if (!x || !y) {
      result->Error("badArguments");
      return;
    }
    const POINT point = {std::lround(*x), std::lround(*y)};
    Enqueue([app = Text(args, "app"), point, result] {
      return Tap(app, point, result);
    });
  } else if (method == "highlight") {
    const auto width = Number(args, "width");
    const auto height = Number(args, "height");
    if (x && y && width && height) {
      ShowHighlight({std::lround(*x), std::lround(*y), std::lround(*x + *width),
                     std::lround(*y + *height)});
    } else {
      HideHighlight();
    }
    result->Success();
  } else {
    result->NotImplemented();
  }
}

void ScreenReader::Enqueue(std::function<Answer()> job) {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    jobs_.push(std::move(job));
  }
  wake_.notify_one();
}

void ScreenReader::Work() {
  while (true) {
    std::function<Answer()> job;
    {
      std::unique_lock<std::mutex> lock(mutex_);
      wake_.wait(lock, [this] { return stopping_ || !jobs_.empty(); });
      if (stopping_) return;
      job = std::move(jobs_.front());
      jobs_.pop();
    }
    Answer answer = job();
    {
      std::lock_guard<std::mutex> lock(mutex_);
      answers_.push(std::move(answer));
    }
    PostMessageW(messages_, kAnswerReady, 0, 0);
  }
}

LRESULT CALLBACK ScreenReader::MessageProc(HWND hwnd, UINT message,
                                           WPARAM wparam, LPARAM lparam) {
  auto self =
      reinterpret_cast<ScreenReader*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (message != kAnswerReady || !self) {
    return DefWindowProcW(hwnd, message, wparam, lparam);
  }
  std::queue<Answer> ready;
  {
    std::lock_guard<std::mutex> lock(self->mutex_);
    std::swap(ready, self->answers_);
  }
  for (; !ready.empty(); ready.pop()) ready.front()();
  return 0;
}

ScreenReader::Answer ScreenReader::Capture(const std::string& app, int width,
                                           Result result) {
  const HWND hwnd = FindAppWindow(app);
  // An app that hangs would keep us waiting for its picture.
  if (!hwnd || IsHungAppWindow(hwnd)) {
    return [result] { result->Error("appNotVisible"); };
  }
  const RECT content = ContentOf(hwnd);
  const int from_width = content.right - content.left;
  const int from_height = content.bottom - content.top;
  if (from_width <= 0 || from_height <= 0) {
    return [result] { result->Error("appNotVisible"); };
  }
  const int height = std::max(
      1, static_cast<int>(
             std::lround(static_cast<double>(width) * from_height / from_width)));
  auto picture = std::make_shared<std::vector<uint8_t>>(
      Photograph(hwnd, from_width, from_height, width, height));
  if (picture->empty() || IsBlack(*picture)) {
    const std::string why = picture->empty() ? "no picture" : "black picture";
    return [result, why] { result->Error("captureFailed", why); };
  }
  return [=] {
    result->Success(EncodableValue(EncodableMap{
        {EncodableValue("width"), EncodableValue(width)},
        {EncodableValue("height"), EncodableValue(height)},
        {EncodableValue("rgba"), EncodableValue(std::move(*picture))},
        {EncodableValue("x"), EncodableValue(static_cast<int>(content.left))},
        {EncodableValue("y"), EncodableValue(static_cast<int>(content.top))},
        {EncodableValue("windowWidth"), EncodableValue(from_width)},
        {EncodableValue("windowHeight"), EncodableValue(from_height)},
    }));
  };
}

ScreenReader::Answer ScreenReader::Tap(const std::string& app, POINT point,
                                       Result result) {
  const HWND hwnd = FindAppWindow(app);
  if (!hwnd) {
    return [result] { result->Error("appNotVisible"); };
  }
  BringToFront(hwnd);
  if (!Covers(point, hwnd)) {
    return [result] { result->Error("appNotVisible"); };
  }
  // The app reads the real pointer, so it has to go there and back.
  POINT before;
  const bool known = GetCursorPos(&before);
  const bool swapped = GetSystemMetrics(SM_SWAPBUTTON) != 0;
  bool sent = Mouse(point, 0);
  Sleep(20);
  sent = Mouse(point, swapped ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_LEFTDOWN) &&
         sent;
  Sleep(40);
  sent =
      Mouse(point, swapped ? MOUSEEVENTF_RIGHTUP : MOUSEEVENTF_LEFTUP) && sent;
  // The click only counts when the pointer is still there on the app's next
  // frame, and a single frame can take longer than 100 ms.
  Sleep(100);
  if (known) SetCursorPos(before.x, before.y);
  return [result, sent] {
    if (sent) {
      result->Success();
    } else {
      result->Error("captureFailed", "click not sent");
    }
  };
}

// --- Frame ---

void ScreenReader::HideHighlight() {
  if (highlight_) ShowWindow(highlight_, SW_HIDE);
}

void ScreenReader::ShowHighlight(RECT rect) {
  const POINT middle = {(rect.left + rect.right) / 2,
                        (rect.top + rect.bottom) / 2};
  const double scale = FlutterDesktopGetDpiForMonitor(MonitorFromPoint(
                           middle, MONITOR_DEFAULTTONEAREST)) /
                       96.0;
  const int margin = static_cast<int>(std::lround(8 * scale));
  InflateRect(&rect, margin, margin);
  const int width = rect.right - rect.left;
  const int height = rect.bottom - rect.top;
  if (width <= 0 || height <= 0 || width > 16384 || height > 16384) return;

  if (!highlight_) {
    // Lets clicks through and never takes the focus from the trainer app.
    highlight_ = CreateWindowExW(
        WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW |
            WS_EX_NOACTIVATE,
        kHighlightClass, L"", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr,
        ThisModule(), nullptr);
    if (!highlight_) return;
  }

  HDC screen = GetDC(nullptr);
  HDC memory = CreateCompatibleDC(screen);
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* pixels = nullptr;
  HBITMAP bitmap =
      CreateDIBSection(screen, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
  if (memory && bitmap) {
    // An orange line with a white edge around a rounded box.
    auto out = static_cast<uint32_t*>(pixels);
    const double inset = 5 * scale;
    const double radius = 12 * scale;
    const double half_width = width / 2.0 - inset;
    const double half_height = height / 2.0 - inset;
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        const double dx = std::abs(x + 0.5 - width / 2.0) - half_width + radius;
        const double dy =
            std::abs(y + 0.5 - height / 2.0) - half_height + radius;
        const double distance =
            std::abs(std::hypot(std::max(dx, 0.0), std::max(dy, 0.0)) +
                     std::min(std::max(dx, dy), 0.0) - radius);
        const double all = std::clamp(4.5 * scale - distance + 0.5, 0.0, 1.0);
        const double orange =
            std::clamp(2.5 * scale - distance + 0.5, 0.0, 1.0);
        // Colors are already multiplied with the opacity, as Windows wants it.
        const auto mix = [&](double color) {
          return static_cast<uint32_t>(
              std::lround(all * (255 + (color - 255) * orange)));
        };
        *out++ = static_cast<uint32_t>(std::lround(all * 255)) << 24 |
                 mix(255) << 16 | mix(107) << 8 | mix(0);
      }
    }
    HGDIOBJ before = SelectObject(memory, bitmap);
    POINT position = {rect.left, rect.top};
    SIZE size = {width, height};
    POINT origin = {0, 0};
    BLENDFUNCTION blend = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    UpdateLayeredWindow(highlight_, screen, &position, &size, memory, &origin,
                        0, &blend, ULW_ALPHA);
    SelectObject(memory, before);
    SetWindowPos(highlight_, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
  }
  if (bitmap) DeleteObject(bitmap);
  if (memory) DeleteDC(memory);
  ReleaseDC(nullptr, screen);
}

}  // namespace keypress_simulator_windows
