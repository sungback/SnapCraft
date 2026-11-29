#ifndef RUNNER_CLIPBOARD_HELPER_H_
#define RUNNER_CLIPBOARD_HELPER_H_

#include <windows.h>

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

std::optional<std::string> GetClipboardFirstFilePath();
bool CopyPngAndFileToClipboard(HWND owner,
                               const std::vector<uint8_t>& png_bytes,
                               const std::wstring& file_path);

#endif  // RUNNER_CLIPBOARD_HELPER_H_
