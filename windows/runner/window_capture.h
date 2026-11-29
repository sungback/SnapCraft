#ifndef RUNNER_WINDOW_CAPTURE_H_
#define RUNNER_WINDOW_CAPTURE_H_

#include <windows.h>

#include <string>

HWND SelectWindowInteractively(HWND app_hwnd);
bool CaptureSelectedWindowToPng(HWND target_hwnd,
                                const std::wstring& output_path);

#endif  // RUNNER_WINDOW_CAPTURE_H_
