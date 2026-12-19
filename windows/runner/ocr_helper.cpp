#include "ocr_helper.h"

#include <windows.h>
#include <roapi.h>
#include <winstring.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/wrappers/corewrappers.h>
#include <windows.foundation.collections.h>
#include <windows.foundation.h>
#include <windows.graphics.imaging.h>
#include <windows.media.ocr.h>
#include <windows.storage.h>
#include <windows.storage.streams.h>

#include <atomic>
#include <memory>
#include <sstream>
#include <string>

namespace {

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;

namespace WF = ABI::Windows::Foundation;
namespace WFC = ABI::Windows::Foundation::Collections;
namespace WGI = ABI::Windows::Graphics::Imaging;
namespace WMO = ABI::Windows::Media::Ocr;
namespace WS = ABI::Windows::Storage;
namespace WSS = ABI::Windows::Storage::Streams;

constexpr DWORD kOcrAwaitTimeoutMs = 30000;

std::string WideToUtf8(const wchar_t* wide, int length) {
  if (!wide || length <= 0) return std::string();
  int size_needed = WideCharToMultiByte(CP_UTF8, 0, wide, length, nullptr, 0,
                                        nullptr, nullptr);
  if (size_needed <= 0) return std::string();
  std::string result(size_needed, '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide, length, &result[0], size_needed,
                      nullptr, nullptr);
  return result;
}

std::string FormatHrError(const char* step, HRESULT hr) {
  std::ostringstream oss;
  oss << step << " (HRESULT=0x" << std::hex << static_cast<unsigned long>(hr)
      << ")";
  return oss.str();
}

WindowsOcrResult MakeError(const char* code, const std::string& message) {
  WindowsOcrResult out;
  out.ok = false;
  out.error_code = code;
  out.error_message = message;
  return out;
}

class RoInitGuard {
 public:
  RoInitGuard() : hr_(RoInitialize(RO_INIT_MULTITHREADED)) {}
  ~RoInitGuard() {
    if (hr_ == S_OK || hr_ == S_FALSE) {
      RoUninitialize();
    }
  }
  HRESULT status() const { return hr_; }

 private:
  HRESULT hr_;
};

void CloseIfClosable(IUnknown* obj) {
  if (!obj) return;
  ComPtr<WF::IClosable> closable;
  if (SUCCEEDED(obj->QueryInterface(IID_PPV_ARGS(&closable))) && closable) {
    closable->Close();
  }
}

struct AwaitState {
  HANDLE event = nullptr;
  std::atomic<AsyncStatus> status{AsyncStatus::Started};

  AwaitState() : event(CreateEventW(nullptr, TRUE, FALSE, nullptr)) {}
  ~AwaitState() {
    if (event) {
      CloseHandle(event);
    }
  }
};

template <typename TAbi, typename TOut>
HRESULT AwaitAsyncOperation(WF::IAsyncOperation<TAbi*>* operation,
                            TOut** out_result) {
  if (!operation || !out_result) return E_POINTER;
  *out_result = nullptr;

  auto state = std::make_shared<AwaitState>();
  if (!state->event) return HRESULT_FROM_WIN32(GetLastError());

  using Handler = WF::IAsyncOperationCompletedHandler<TAbi*>;
  auto callback = Callback<Handler>(
      [state](WF::IAsyncOperation<TAbi*>* /*async*/,
              AsyncStatus status) -> HRESULT {
        state->status.store(status, std::memory_order_release);
        SetEvent(state->event);
        return S_OK;
      });
  if (!callback) return E_OUTOFMEMORY;

  HRESULT hr = operation->put_Completed(callback.Get());
  if (FAILED(hr)) return hr;

  DWORD wait = WaitForSingleObject(state->event, kOcrAwaitTimeoutMs);
  if (wait == WAIT_TIMEOUT) {
    ComPtr<WF::IAsyncInfo> info;
    if (SUCCEEDED(operation->QueryInterface(IID_PPV_ARGS(&info))) && info) {
      info->Cancel();
    }
    return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
  }
  if (wait != WAIT_OBJECT_0) {
    return HRESULT_FROM_WIN32(GetLastError());
  }

  AsyncStatus status = state->status.load(std::memory_order_acquire);
  if (status != AsyncStatus::Completed) {
    ComPtr<WF::IAsyncInfo> info;
    HRESULT error_code = E_FAIL;
    if (SUCCEEDED(operation->QueryInterface(IID_PPV_ARGS(&info))) && info) {
      info->get_ErrorCode(&error_code);
    }
    return FAILED(error_code) ? error_code : E_FAIL;
  }

  return operation->GetResults(out_result);
}

}  // namespace

WindowsOcrResult RecognizeTextFromImagePath(const std::wstring& image_path) {
  if (image_path.empty()) {
    return MakeError("INVALID_ARGS", "OCR image path is empty.");
  }

  RoInitGuard ro_init;
  if (FAILED(ro_init.status()) && ro_init.status() != RPC_E_CHANGED_MODE) {
    return MakeError("OCR_INIT_FAILED",
                     FormatHrError("RoInitialize failed", ro_init.status()));
  }

  // 1. StorageFile 로드
  ComPtr<WS::IStorageFileStatics> file_statics;
  HRESULT hr = WF::GetActivationFactory(
      HStringReference(RuntimeClass_Windows_Storage_StorageFile).Get(),
      &file_statics);
  if (FAILED(hr)) {
    return MakeError(
        "LOAD_FAILED",
        FormatHrError("Failed to get StorageFile statics", hr));
  }

  ComPtr<WF::IAsyncOperation<WS::StorageFile*>> file_op;
  hr = file_statics->GetFileFromPathAsync(
      HStringReference(image_path.c_str()).Get(), &file_op);
  if (FAILED(hr)) {
    return MakeError("LOAD_FAILED",
                     FormatHrError("GetFileFromPathAsync failed", hr));
  }

  ComPtr<WS::IStorageFile> storage_file;
  hr = AwaitAsyncOperation(file_op.Get(), storage_file.GetAddressOf());
  if (FAILED(hr) || !storage_file) {
    return MakeError("LOAD_FAILED",
                     FormatHrError("Failed to open OCR image file", hr));
  }

  // 2. 읽기 스트림 열기
  ComPtr<WF::IAsyncOperation<WSS::IRandomAccessStream*>> stream_op;
  hr = storage_file->OpenAsync(WS::FileAccessMode_Read, &stream_op);
  if (FAILED(hr)) {
    return MakeError("LOAD_FAILED", FormatHrError("OpenAsync failed", hr));
  }

  ComPtr<WSS::IRandomAccessStream> stream;
  hr = AwaitAsyncOperation(stream_op.Get(), stream.GetAddressOf());
  if (FAILED(hr) || !stream) {
    return MakeError("LOAD_FAILED",
                     FormatHrError("Failed to open image stream", hr));
  }

  struct StreamCloser {
    WSS::IRandomAccessStream* ptr;
    ~StreamCloser() { CloseIfClosable(ptr); }
  } stream_closer{stream.Get()};

  // 3. BitmapDecoder -> SoftwareBitmap 디코딩
  ComPtr<WGI::IBitmapDecoderStatics> decoder_statics;
  hr = WF::GetActivationFactory(
      HStringReference(RuntimeClass_Windows_Graphics_Imaging_BitmapDecoder)
          .Get(),
      &decoder_statics);
  if (FAILED(hr)) {
    return MakeError(
        "LOAD_FAILED",
        FormatHrError("Failed to get BitmapDecoder statics", hr));
  }

  ComPtr<WF::IAsyncOperation<WGI::BitmapDecoder*>> decoder_op;
  hr = decoder_statics->CreateAsync(stream.Get(), &decoder_op);
  if (FAILED(hr)) {
    return MakeError("LOAD_FAILED",
                     FormatHrError("BitmapDecoder::CreateAsync failed", hr));
  }

  ComPtr<WGI::IBitmapDecoder> decoder;
  hr = AwaitAsyncOperation(decoder_op.Get(), decoder.GetAddressOf());
  if (FAILED(hr) || !decoder) {
    return MakeError("LOAD_FAILED",
                     FormatHrError("Failed to decode OCR image", hr));
  }

  ComPtr<WGI::IBitmapFrameWithSoftwareBitmap> frame_with_bitmap;
  hr = decoder.As(&frame_with_bitmap);
  if (FAILED(hr)) {
    return MakeError(
        "LOAD_FAILED",
        FormatHrError("QueryInterface IBitmapFrameWithSoftwareBitmap failed",
                      hr));
  }

  ComPtr<WF::IAsyncOperation<WGI::SoftwareBitmap*>> bitmap_op;
  hr = frame_with_bitmap->GetSoftwareBitmapAsync(&bitmap_op);
  if (FAILED(hr)) {
    return MakeError("LOAD_FAILED",
                     FormatHrError("GetSoftwareBitmapAsync failed", hr));
  }

  ComPtr<WGI::ISoftwareBitmap> bitmap;
  hr = AwaitAsyncOperation(bitmap_op.Get(), bitmap.GetAddressOf());
  if (FAILED(hr) || !bitmap) {
    return MakeError("LOAD_FAILED",
                     FormatHrError("Failed to obtain SoftwareBitmap", hr));
  }

  struct BitmapCloser {
    WGI::ISoftwareBitmap* ptr;
    ~BitmapCloser() { CloseIfClosable(ptr); }
  } bitmap_closer{bitmap.Get()};

  // 4. 사용자 프로필 언어 기반 OCR 엔진 생성
  ComPtr<WMO::IOcrEngineStatics> ocr_statics;
  hr = WF::GetActivationFactory(
      HStringReference(RuntimeClass_Windows_Media_Ocr_OcrEngine).Get(),
      &ocr_statics);
  if (FAILED(hr)) {
    return MakeError("OCR_ERROR",
                     FormatHrError("Failed to get OcrEngine statics", hr));
  }

  ComPtr<WMO::IOcrEngine> engine;
  hr = ocr_statics->TryCreateFromUserProfileLanguages(&engine);
  if (FAILED(hr) || !engine) {
    return MakeError(
        "OCR_NO_LANGUAGE_PACK",
        "No OCR language pack available for user profile languages.");
  }

  // 5. OCR 실행
  ComPtr<WF::IAsyncOperation<WMO::OcrResult*>> recognize_op;
  hr = engine->RecognizeAsync(bitmap.Get(), &recognize_op);
  if (FAILED(hr)) {
    return MakeError("OCR_ERROR",
                     FormatHrError("OcrEngine::RecognizeAsync failed", hr));
  }

  ComPtr<WMO::IOcrResult> ocr_result;
  hr = AwaitAsyncOperation(recognize_op.Get(), ocr_result.GetAddressOf());
  if (FAILED(hr) || !ocr_result) {
    if (hr == HRESULT_FROM_WIN32(ERROR_TIMEOUT)) {
      return MakeError("OCR_TIMEOUT", "Windows OCR timed out.");
    }
    return MakeError("OCR_ERROR",
                     FormatHrError("Windows OCR recognition failed", hr));
  }

  // 6. 인식된 라인 텍스트 결합
  ComPtr<WFC::IVectorView<WMO::OcrLine*>> lines;
  hr = ocr_result->get_Lines(&lines);
  if (FAILED(hr) || !lines) {
    return MakeError("OCR_ERROR",
                     FormatHrError("Failed to read OCR result lines", hr));
  }

  unsigned int count = 0;
  hr = lines->get_Size(&count);
  if (FAILED(hr)) {
    return MakeError("OCR_ERROR",
                     FormatHrError("Failed to get OCR line count", hr));
  }

  std::string combined;
  for (unsigned int i = 0; i < count; ++i) {
    ComPtr<WMO::IOcrLine> line;
    if (FAILED(lines->GetAt(i, &line)) || !line) continue;
    HSTRING text_hstr = nullptr;
    if (FAILED(line->get_Text(&text_hstr)) || !text_hstr) continue;
    UINT32 len = 0;
    const wchar_t* raw = WindowsGetStringRawBuffer(text_hstr, &len);
    if (!combined.empty()) combined.push_back('\n');
    combined.append(WideToUtf8(raw, static_cast<int>(len)));
    WindowsDeleteString(text_hstr);
  }

  WindowsOcrResult out;
  out.ok = true;
  out.text_utf8 = std::move(combined);
  return out;
}
