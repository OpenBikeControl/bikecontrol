#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "app_switcher.h"

// This must be included before many other Windows headers.
#include <windows.h>

#include <dwmapi.h>

#include <algorithm>
#include <cwctype>
#include <string>
#include <vector>

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace keypress_simulator_windows {

namespace {

// A key no keyboard has and no app listens to.
constexpr WORD kUnusedKey = 0xE8;

std::wstring Lower(std::wstring text) {
  std::transform(text.begin(), text.end(), text.begin(),
                 [](wchar_t c) { return static_cast<wchar_t>(towlower(c)); });
  return text;
}

std::wstring Wide(const std::string& text) {
  const int size = MultiByteToWideChar(CP_UTF8, 0, text.data(),
                                       static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      wide.data(), size);
  return wide;
}

std::string Utf8(const std::wstring& text) {
  const int size =
      WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                          nullptr, 0, nullptr, nullptr);
  std::string narrow(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      narrow.data(), size, nullptr, nullptr);
  return narrow;
}

DWORD ProcessOf(HWND hwnd) {
  DWORD process = 0;
  GetWindowThreadProcessId(hwnd, &process);
  return process;
}

// File name of the window's program, without ".exe".
std::wstring ProgramOf(HWND hwnd) {
  HANDLE process =
      OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, ProcessOf(hwnd));
  if (!process) return L"";
  wchar_t path[1024];
  DWORD size = 1024;
  const BOOL known = QueryFullProcessImageNameW(process, 0, path, &size);
  CloseHandle(process);
  if (!known) return L"";
  std::wstring name(path, size);
  const size_t slash = name.find_last_of(L'\\');
  if (slash != std::wstring::npos) name = name.substr(slash + 1);
  const size_t dot = name.find_last_of(L'.');
  return dot == std::wstring::npos ? name : name.substr(0, dot);
}

std::vector<std::wstring> Names(const EncodableMap& args) {
  std::vector<std::wstring> names;
  auto it = args.find(EncodableValue("apps"));
  if (it == args.end()) return names;
  if (auto list = std::get_if<EncodableList>(&it->second)) {
    for (const auto& item : *list) {
      auto name = std::get_if<std::string>(&item);
      if (name && !name->empty()) names.push_back(Lower(Wide(*name)));
    }
  }
  return names;
}

bool Matches(HWND hwnd, const std::vector<std::wstring>& names) {
  const std::wstring program = Lower(ProgramOf(hwnd));
  return std::any_of(names.begin(), names.end(), [&](const std::wstring& name) {
    return program.find(name) != std::wstring::npos;
  });
}

// A window Alt+Tab would offer.
bool IsAppWindow(HWND hwnd) {
  if (!IsWindowVisible(hwnd) || GetWindowTextLengthW(hwnd) == 0) return false;
  const LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
  if (style & (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE)) return false;
  if (GetWindow(hwnd, GW_OWNER) && !(style & WS_EX_APPWINDOW)) return false;
  DWORD cloaked = 0;
  DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked));
  // On another desktop, or a suspended store app.
  return !cloaked && hwnd != GetShellWindow();
}

struct Windows {
  const std::vector<std::wstring>* names;
  // The last used of each kind, an open window before a minimized one.
  HWND target = nullptr;
  HWND other = nullptr;
};

BOOL CALLBACK Consider(HWND hwnd, LPARAM lparam) {
  auto windows = reinterpret_cast<Windows*>(lparam);
  if (!IsAppWindow(hwnd) || ProcessOf(hwnd) == GetCurrentProcessId()) {
    return TRUE;
  }
  HWND& place = Matches(hwnd, *windows->names) ? windows->target : windows->other;
  // Minimizing moves a window behind all others, so the latest comes last.
  if (!place || IsIconic(place)) place = hwnd;
  return TRUE;
}

bool BringToFront(HWND hwnd) {
  if (IsIconic(hwnd)) ShowWindowAsync(hwnd, SW_RESTORE);
  // Windows only lets the program with the latest input do this.
  INPUT key[2] = {};
  key[0].type = key[1].type = INPUT_KEYBOARD;
  key[0].ki.wVk = key[1].ki.wVk = kUnusedKey;
  key[1].ki.dwFlags = KEYEVENTF_KEYUP;
  SendInput(2, key, sizeof(INPUT));
  SetForegroundWindow(hwnd);
  for (int i = 0; i < 60; i++) {
    if (ProcessOf(GetForegroundWindow()) == ProcessOf(hwnd)) return true;
    Sleep(5);
  }
  return false;
}

}  // namespace

void SwitchApp(
    const EncodableMap& args,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto names = Names(args);
  Windows windows;
  windows.names = &names;
  EnumWindows(Consider, reinterpret_cast<LPARAM>(&windows));
  if (!windows.target) {
    result->Error("notRunning");
    return;
  }
  const bool to_other =
      ProcessOf(GetForegroundWindow()) == ProcessOf(windows.target);
  const HWND next = to_other ? windows.other : windows.target;
  if (!next) {
    result->Error("noOtherApp");
    return;
  }
  if (!BringToFront(next)) {
    result->Error("refused");
    return;
  }
  result->Success(EncodableValue(EncodableMap{
      {EncodableValue("name"), EncodableValue(Utf8(ProgramOf(next)))},
      {EncodableValue("isTarget"), EncodableValue(!to_other)},
  }));
}

void FrontApp(
    const EncodableMap& args,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const HWND front = GetForegroundWindow();
  const char* answer = "other";
  if (front && ProcessOf(front) == GetCurrentProcessId()) {
    answer = "self";
  } else if (front && Matches(front, Names(args))) {
    answer = "target";
  }
  result->Success(EncodableValue(answer));
}

}  // namespace keypress_simulator_windows
