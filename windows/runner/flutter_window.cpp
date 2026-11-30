#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <spellcheck.h>
#include <wrl/client.h>

#include <algorithm>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

constexpr CLSID kSpellCheckerFactoryClsid = {
    0x7ab36653,
    0x1796,
    0x484b,
    {0xbd, 0xfa, 0xe7, 0x4f, 0x1d, 0xb7, 0xc1, 0xdc}};

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int length = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
      static_cast<int>(utf8.size()), nullptr, 0);
  if (length <= 0) return std::wstring();
  std::wstring utf16(length, L'\0');
  if (::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
                            static_cast<int>(utf8.size()), utf16.data(),
                            length) <= 0) {
    return std::wstring();
  }
  return utf16;
}

flutter::EncodableList CheckSpelling(const std::string& locale_utf8,
                                     const std::string& text_utf8) {
  flutter::EncodableList result;
  std::wstring text = Utf16FromUtf8(text_utf8);
  if (text.empty()) return result;

  Microsoft::WRL::ComPtr<ISpellCheckerFactory> factory;
  if (FAILED(::CoCreateInstance(kSpellCheckerFactoryClsid, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&factory)))) {
    return result;
  }

  std::wstring locale = Utf16FromUtf8(locale_utf8);
  std::replace(locale.begin(), locale.end(), L'_', L'-');
  BOOL supported = FALSE;
  if (locale.empty() || FAILED(factory->IsSupported(locale.c_str(), &supported)) ||
      !supported) {
    locale = L"pt-BR";
    supported = FALSE;
    if (FAILED(factory->IsSupported(locale.c_str(), &supported)) || !supported) {
      return result;
    }
  }

  Microsoft::WRL::ComPtr<ISpellChecker> checker;
  if (FAILED(factory->CreateSpellChecker(locale.c_str(), &checker))) {
    return result;
  }
  Microsoft::WRL::ComPtr<IEnumSpellingError> errors;
  if (FAILED(checker->Check(text.c_str(), &errors))) return result;

  while (true) {
    ISpellingError* raw_error = nullptr;
    if (errors->Next(&raw_error) != S_OK || raw_error == nullptr) break;
    Microsoft::WRL::ComPtr<ISpellingError> error;
    error.Attach(raw_error);

    ULONG start = 0;
    ULONG length = 0;
    if (FAILED(error->get_StartIndex(&start)) ||
        FAILED(error->get_Length(&length)) || length == 0 ||
        start + length > text.size()) {
      continue;
    }

    flutter::EncodableList suggestions;
    LPWSTR replacement = nullptr;
    if (SUCCEEDED(error->get_Replacement(&replacement)) && replacement != nullptr) {
      suggestions.emplace_back(Utf8FromUtf16(replacement));
      ::CoTaskMemFree(replacement);
    }

    const std::wstring word = text.substr(start, length);
    Microsoft::WRL::ComPtr<IEnumString> suggestion_enum;
    if (SUCCEEDED(checker->Suggest(word.c_str(), &suggestion_enum))) {
      for (int index = 0; index < 6; ++index) {
        LPOLESTR suggestion = nullptr;
        ULONG fetched = 0;
        if (suggestion_enum->Next(1, &suggestion, &fetched) != S_OK ||
            fetched == 0 || suggestion == nullptr) {
          break;
        }
        const std::string value = Utf8FromUtf16(suggestion);
        ::CoTaskMemFree(suggestion);
        const bool duplicate = std::any_of(
            suggestions.begin(), suggestions.end(),
            [&value](const flutter::EncodableValue& existing) {
              const std::string* text = std::get_if<std::string>(&existing);
              return text != nullptr && *text == value;
            });
        if (!value.empty() && !duplicate) suggestions.emplace_back(value);
      }
    }

    flutter::EncodableMap item;
    item[flutter::EncodableValue("start")] =
        flutter::EncodableValue(static_cast<int>(start));
    item[flutter::EncodableValue("end")] =
        flutter::EncodableValue(static_cast<int>(start + length));
    item[flutter::EncodableValue("suggestions")] =
        flutter::EncodableValue(suggestions);
    result.emplace_back(item);
  }
  return result;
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
  image_text_bridge_ = std::make_unique<ImageTextBridge>(flutter_controller_->engine()->messenger(), GetHandle());
  spell_check_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "inksync/spell_check",
          &flutter::StandardMethodCodec::GetInstance());
  spell_check_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "check") {
          result->NotImplemented();
          return;
        }
        const auto* arguments =
            std::get_if<flutter::EncodableMap>(call.arguments());
        if (arguments == nullptr) {
          result->Error("invalid_arguments", "Expected a map.");
          return;
        }
        const auto locale_it =
            arguments->find(flutter::EncodableValue("locale"));
        const auto text_it = arguments->find(flutter::EncodableValue("text"));
        if (locale_it == arguments->end() || text_it == arguments->end()) {
          result->Error("invalid_arguments", "Missing locale or text.");
          return;
        }
        const auto* locale = std::get_if<std::string>(&locale_it->second);
        const auto* text = std::get_if<std::string>(&text_it->second);
        if (locale == nullptr || text == nullptr) {
          result->Error("invalid_arguments", "Locale and text must be strings.");
          return;
        }
        result->Success(flutter::EncodableValue(CheckSpelling(*locale, *text)));
      });
  presentation_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "inksync/presentation",
      &flutter::StandardMethodCodec::GetInstance());
  presentation_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "setFullscreen") { result->NotImplemented(); return; }
        const auto* enabled = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
        if (!enabled) { result->Error("invalid_arguments", "Expected a boolean."); return; }
        const HWND window = GetHandle();
        if (*enabled && !presentation_fullscreen_) {
          MONITORINFO monitor = {};
          monitor.cbSize = sizeof(monitor);
          presentation_placement_.length = sizeof(presentation_placement_);
          if (!GetWindowPlacement(window, &presentation_placement_) ||
              !GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor)) {
            result->Error("fullscreen", "Cannot read window placement."); return;
          }
          presentation_style_ = GetWindowLongPtr(window, GWL_STYLE);
          SetWindowLongPtr(window, GWL_STYLE, presentation_style_ & ~WS_OVERLAPPEDWINDOW);
          if (!SetWindowPos(window, nullptr, monitor.rcMonitor.left, monitor.rcMonitor.top,
              monitor.rcMonitor.right - monitor.rcMonitor.left,
              monitor.rcMonitor.bottom - monitor.rcMonitor.top, SWP_NOZORDER | SWP_FRAMECHANGED)) {
            SetWindowLongPtr(window, GWL_STYLE, presentation_style_);
            SetWindowPlacement(window, &presentation_placement_);
            SetWindowPos(window, nullptr, 0, 0, 0, 0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
            result->Error("fullscreen", "Cannot enter fullscreen."); return;
          }
          presentation_fullscreen_ = true;
        } else if (!*enabled && presentation_fullscreen_) {
          SetWindowLongPtr(window, GWL_STYLE, presentation_style_);
          SetWindowPlacement(window, &presentation_placement_);
          SetWindowPos(window, nullptr, 0, 0, 0, 0,
              SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
          presentation_fullscreen_ = false;
        }
        result->Success();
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
  if (flutter_controller_) {
    image_text_bridge_.reset();
    spell_check_channel_.reset();
    presentation_channel_.reset();
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == ImageTextBridge::kCompleted) {
    if (image_text_bridge_) image_text_bridge_->Complete();
    return 0;
  }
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
