#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <mmsystem.h>
#include <windows.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

// Packaged layout: <exe dir>\data\flutter_assets\assets\audio\bgm.wav.
// Use an absolute path: PlaySound resolves relative paths against the current
// working directory, which is not the exe directory when launched from a
// shortcut, and the music would silently never start.
std::wstring BgmPath() {
  wchar_t exe_path[MAX_PATH] = {0};
  const DWORD len = GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  std::wstring dir(exe_path, len);
  const size_t slash = dir.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    dir = dir.substr(0, slash);
  }
  return dir + L"\\data\\flutter_assets\\assets\\audio\\bgm.wav";
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  // v1.13: implement the `cellsim/sfx` channel on desktop. Before this the
  // Dart side silently degraded on Windows, so the game had no music at all.
  // Only `music` is implemented; `crit` returns success so the Dart helper
  // does not mark the channel unavailable for future effects.
  sfx_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "cellsim/sfx",
          &flutter::StandardMethodCodec::GetInstance());
  sfx_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() == "music") {
          bool enabled = true;
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args != nullptr) {
            const auto it =
                args->find(flutter::EncodableValue(std::string("enabled")));
            if (it != args->end()) {
              if (const bool* v = std::get_if<bool>(&it->second)) {
                enabled = *v;
              }
            }
          }
          if (enabled) {
            PlaySoundW(BgmPath().c_str(), nullptr,
                       SND_FILENAME | SND_ASYNC | SND_LOOP | SND_NODEFAULT);
          } else {
            PlaySoundW(nullptr, nullptr, 0);
          }
          result->Success();
          return;
        }
        if (call.method_name() == "crit") {
          result->Success();
          return;
        }
        result->NotImplemented();
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  PlaySoundW(nullptr, nullptr, 0);
  sfx_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
