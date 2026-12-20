#include "flutter_window.h"

#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <cwctype>
#include <optional>
#include <string>
#include <thread>
#include <vector>

#include "clipboard_helper.h"
#include "flutter/generated_plugin_registrant.h"
#include "ocr_helper.h"
#include "window_capture.h"

namespace {

constexpr UINT kOcrCompletedMessage = WM_APP + 1;

struct OcrCompletionPayload {
  uint64_t request_id = 0;
  WindowsOcrResult ocr_result;
};

// UTF-8 문자열(Flutter 채널 인자)을 Win32 API용 UTF-16 와이드 문자열로 변환합니다.
std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int size_needed = MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (size_needed <= 0) return std::wstring();
  std::wstring result(size_needed, 0);
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      &result[0], size_needed);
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

  // 1. Windows 화면 캡처 채널 (`snap_craft/windows_capture`)
  // 영역 캡처(`ms-screenclip://`) 상태 폴링과 네이티브 Win32 창 선택 캡처를 처리합니다.
  capture_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "snap_craft/windows_capture",
          &flutter::StandardMethodCodec::GetInstance());

  capture_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "startRegionCapture") {
          auto result_code = reinterpret_cast<INT_PTR>(ShellExecuteW(
              nullptr, L"open", L"ms-screenclip://?clippingMode=Rectangle",
              nullptr, nullptr, SW_SHOWNORMAL));
          if (result_code <= 32) {
            result->Error("CAPTURE_LAUNCH_FAILED",
                          "Unable to start Windows screen clipping");
          } else {
            result->Success();
          }
        } else if (call.method_name() == "regionCaptureState") {
          HWND foreground = GetForegroundWindow();
          DWORD process_id = 0;
          GetWindowThreadProcessId(foreground, &process_id);
          HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE,
                                       process_id);
          wchar_t name[MAX_PATH] = {};
          DWORD length = MAX_PATH;
          bool active = false;
          if (process) {
            if (QueryFullProcessImageNameW(process, 0, name, &length)) {
              std::wstring path(name, length);
              std::transform(path.begin(), path.end(), path.begin(),
                             [](wchar_t c) { return std::towlower(c); });
              active =
                  path.find(L"screenclippinghost.exe") != std::wstring::npos ||
                  path.find(L"snippingtool.exe") != std::wstring::npos;
            }
            CloseHandle(process);
          }
          flutter::EncodableMap state;
          state[flutter::EncodableValue("active")] =
              flutter::EncodableValue(active);
          state[flutter::EncodableValue("image")] = flutter::EncodableValue(
              IsClipboardFormatAvailable(CF_BITMAP) != FALSE);
          result->Success(flutter::EncodableValue(state));
        } else if (call.method_name() == "captureWindow") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            result->Error("INVALID_ARGS", "Expected map arguments");
            return;
          }
          auto it = args->find(flutter::EncodableValue("path"));
          if (it == args->end() ||
              !std::holds_alternative<std::string>(it->second)) {
            result->Error("INVALID_ARGS", "Missing path argument");
            return;
          }
          std::string path_utf8 = std::get<std::string>(it->second);
          std::wstring path_wide = Utf8ToWide(path_utf8);

          HWND selected = SelectWindowInteractively(GetHandle());
          if (selected == nullptr) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          bool ok = CaptureSelectedWindowToPng(selected, path_wide);
          result->Success(flutter::EncodableValue(ok));
        } else {
          result->NotImplemented();
        }
      });

  // 2. 멀티 포맷 클립보드 채널 (`snap_craft/clipboard`)
  // GUI 앱용 이미지(PNG/DIB)와 터미널 에이전트용 파일 경로(HDROP/텍스트)를 함께 기록합니다.
  clipboard_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "snap_craft/clipboard",
          &flutter::StandardMethodCodec::GetInstance());

  clipboard_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "currentFilePath") {
          auto path = GetClipboardFirstFilePath();
          if (path.has_value()) {
            result->Success(flutter::EncodableValue(*path));
          } else {
            result->Success();
          }
        } else if (call.method_name() == "copyImageAndFile") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            result->Error("INVALID_ARGS", "Missing map arguments");
            return;
          }
          auto bytes_it = args->find(flutter::EncodableValue("bytes"));
          auto path_it = args->find(flutter::EncodableValue("path"));
          if (bytes_it == args->end() ||
              path_it == args->end() ||
              !std::holds_alternative<std::vector<uint8_t>>(bytes_it->second) ||
              !std::holds_alternative<std::string>(path_it->second)) {
            result->Error("INVALID_ARGS", "Missing bytes or path");
            return;
          }
          const auto& png_bytes =
              std::get<std::vector<uint8_t>>(bytes_it->second);
          const auto& path_utf8 = std::get<std::string>(path_it->second);
          const bool ok = CopyPngAndFileToClipboard(
              GetHandle(), png_bytes, Utf8ToWide(path_utf8));
          result->Success(flutter::EncodableValue(ok));
        } else {
          result->NotImplemented();
        }
      });

  // 3. Windows 로컬 OCR 채널 (`snap_craft/ocr`)
  // WinRT Windows.Media.Ocr을 백그라운드 스레드에서 실행하고 UI 스레드로 결과를 회신합니다.
  ocr_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "snap_craft/ocr",
          &flutter::StandardMethodCodec::GetInstance());

  ocr_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "recognizeText") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            result->Error("INVALID_ARGS", "Missing map arguments");
            return;
          }
          auto path_it = args->find(flutter::EncodableValue("path"));
          if (path_it == args->end() ||
              !std::holds_alternative<std::string>(path_it->second)) {
            result->Error("INVALID_ARGS", "Missing path");
            return;
          }
          std::wstring path_wide =
              Utf8ToWide(std::get<std::string>(path_it->second));
          HWND hwnd = GetHandle();
          const uint64_t request_id = next_ocr_request_id_++;
          pending_ocr_results_.emplace(request_id, std::move(result));
          auto* payload = new OcrCompletionPayload{request_id, {}};
          std::thread([hwnd, path_wide = std::move(path_wide), payload]() {
            payload->ocr_result = RecognizeTextFromImagePath(path_wide);
            if (!PostMessageW(hwnd, kOcrCompletedMessage, 0,
                              reinterpret_cast<LPARAM>(payload))) {
              delete payload;
            }
          }).detach();
        } else {
          result->NotImplemented();
        }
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
  pending_ocr_results_.clear();
  ocr_channel_.reset();
  clipboard_channel_.reset();
  capture_channel_.reset();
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
    case kOcrCompletedMessage: {
      std::unique_ptr<OcrCompletionPayload> payload(
          reinterpret_cast<OcrCompletionPayload*>(lparam));
      if (!payload || !flutter_controller_) {
        return 0;
      }
      auto it = pending_ocr_results_.find(payload->request_id);
      if (it == pending_ocr_results_.end()) {
        return 0;
      }
      auto result = std::move(it->second);
      pending_ocr_results_.erase(it);
      if (result) {
        if (payload->ocr_result.ok) {
          result->Success(
              flutter::EncodableValue(payload->ocr_result.text_utf8));
        } else {
          result->Error(payload->ocr_result.error_code,
                        payload->ocr_result.error_message);
        }
      }
      return 0;
    }
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
