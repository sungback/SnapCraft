#ifndef RUNNER_OCR_HELPER_H_
#define RUNNER_OCR_HELPER_H_

#include <string>

struct WindowsOcrResult {
  bool ok = false;
  std::string text_utf8;
  std::string error_code;
  std::string error_message;
};

// 지정한 이미지 파일 경로에서 Windows 내장 WinRT OCR(Windows.Media.Ocr)로
// 텍스트를 추출합니다. COM/WinRT 초기화(MTA)를 내부에서 처리하므로
// 백그라운드 워커 스레드에서 호출해도 안전합니다.
WindowsOcrResult RecognizeTextFromImagePath(const std::wstring& image_path);

#endif  // RUNNER_OCR_HELPER_H_
