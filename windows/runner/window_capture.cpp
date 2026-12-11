#include "window_capture.h"

#include <atlimage.h>
#include <dwmapi.h>

#include <algorithm>

#ifndef DWMWA_EXTENDED_FRAME_BOUNDS
#define DWMWA_EXTENDED_FRAME_BOUNDS 9
#endif

#ifndef DWMWA_CLOAKED
#define DWMWA_CLOAKED 14
#endif

namespace {

// Windows 10/11의 투명 그림자(약 7px) 여백을 제외한 실제 창 영역을 구합니다.
bool GetVisibleWindowBounds(HWND hwnd, RECT* out_rect) {
  if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS,
                                      out_rect, sizeof(RECT)))) {
    return true;
  }
  return GetWindowRect(hwnd, out_rect) != FALSE;
}

struct EnumSearchContext {
  POINT pt;
  HWND ignore_app;
  HWND ignore_overlay;
  HWND ignore_highlight;
  HWND found_hwnd;
};

// 커서 아래에서 캡처 대상이 될 최상위 창을 찾습니다(바탕화면·작업표시줄·자기 자신 제외).
BOOL CALLBACK EnumWindowsAtPointProc(HWND hwnd, LPARAM lparam) {
  auto* ctx = reinterpret_cast<EnumSearchContext*>(lparam);
  if (hwnd == ctx->ignore_app || hwnd == ctx->ignore_overlay ||
      hwnd == ctx->ignore_highlight) {
    return TRUE;
  }
  if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) {
    return TRUE;
  }

  DWORD cloaked = 0;
  if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked,
                                      sizeof(cloaked))) &&
      cloaked != 0) {
    return TRUE;
  }

  LONG ex_style = GetWindowLongW(hwnd, GWL_EXSTYLE);
  if ((ex_style & WS_EX_TRANSPARENT) != 0) {
    return TRUE;
  }

  wchar_t class_name[64] = {0};
  if (GetClassNameW(hwnd, class_name, 63) > 0) {
    if (wcscmp(class_name, L"Progman") == 0 ||
        wcscmp(class_name, L"WorkerW") == 0 ||
        wcscmp(class_name, L"Shell_TrayWnd") == 0 ||
        wcscmp(class_name, L"Shell_SecondaryTrayWnd") == 0) {
      return TRUE;
    }
  }

  RECT bounds{};
  if (!GetVisibleWindowBounds(hwnd, &bounds)) {
    return TRUE;
  }
  if (bounds.right - bounds.left < 20 || bounds.bottom - bounds.top < 20) {
    return TRUE;
  }

  if (PtInRect(&bounds, ctx->pt)) {
    ctx->found_hwnd = hwnd;
    return FALSE;  // Stop enumeration; found topmost window in Z-order
  }
  return TRUE;
}

HWND FindTopWindowAtPoint(POINT pt, HWND ignore_app, HWND ignore_overlay,
                          HWND ignore_highlight) {
  EnumSearchContext ctx{};
  ctx.pt = pt;
  ctx.ignore_app = ignore_app;
  ctx.ignore_overlay = ignore_overlay;
  ctx.ignore_highlight = ignore_highlight;
  ctx.found_hwnd = nullptr;
  EnumWindows(EnumWindowsAtPointProc, reinterpret_cast<LPARAM>(&ctx));
  return ctx.found_hwnd;
}

struct WindowPickerState {
  HWND app_hwnd = nullptr;
  HWND overlay_hwnd = nullptr;
  HWND highlight_hwnd = nullptr;
  HWND hovered_hwnd = nullptr;
  HWND selected_hwnd = nullptr;
  bool done = false;
};

WindowPickerState g_picker_state;

void UpdateHoveredHighlight(POINT pt) {
  HWND target = FindTopWindowAtPoint(
      pt, g_picker_state.app_hwnd, g_picker_state.overlay_hwnd,
      g_picker_state.highlight_hwnd);
  if (target == g_picker_state.hovered_hwnd) {
    return;
  }
  g_picker_state.hovered_hwnd = target;

  if (target != nullptr && g_picker_state.highlight_hwnd != nullptr) {
    RECT rect{};
    if (GetVisibleWindowBounds(target, &rect)) {
      int w = rect.right - rect.left;
      int h = rect.bottom - rect.top;
      SetWindowPos(g_picker_state.highlight_hwnd, HWND_TOPMOST, rect.left,
                   rect.top, w, h, SWP_NOACTIVATE | SWP_SHOWWINDOW);
      InvalidateRect(g_picker_state.highlight_hwnd, nullptr, TRUE);
      UpdateWindow(g_picker_state.highlight_hwnd);
      return;
    }
  }

  if (g_picker_state.highlight_hwnd != nullptr) {
    ShowWindow(g_picker_state.highlight_hwnd, SW_HIDE);
  }
}

LRESULT CALLBACK HighlightWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                  LPARAM lparam) {
  if (msg == WM_PAINT) {
    PAINTSTRUCT ps{};
    HDC hdc = BeginPaint(hwnd, &ps);
    RECT rc{};
    GetClientRect(hwnd, &rc);

    // Fill interior with color-key black (transparent)
    HBRUSH bg_brush = CreateSolidBrush(RGB(0, 0, 0));
    FillRect(hdc, &rc, bg_brush);
    DeleteObject(bg_brush);

    // Draw a 4px bright blue highlight border (#3B82F6)
    HBRUSH border_brush = CreateSolidBrush(RGB(59, 130, 246));
    const int thickness = 4;
    RECT top_rc = {rc.left, rc.top, rc.right, rc.top + thickness};
    RECT bottom_rc = {rc.left, rc.bottom - thickness, rc.right, rc.bottom};
    RECT left_rc = {rc.left, rc.top, rc.left + thickness, rc.bottom};
    RECT right_rc = {rc.right - thickness, rc.top, rc.right, rc.bottom};
    FillRect(hdc, &top_rc, border_brush);
    FillRect(hdc, &bottom_rc, border_brush);
    FillRect(hdc, &left_rc, border_brush);
    FillRect(hdc, &right_rc, border_brush);
    DeleteObject(border_brush);

    EndPaint(hwnd, &ps);
    return 0;
  }
  return DefWindowProcW(hwnd, msg, wparam, lparam);
}

LRESULT CALLBACK OverlayWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                LPARAM lparam) {
  switch (msg) {
    case WM_SETCURSOR:
      SetCursor(LoadCursor(nullptr, IDC_CROSS));
      return TRUE;
    case WM_MOUSEMOVE: {
      POINT pt{};
      GetCursorPos(&pt);
      UpdateHoveredHighlight(pt);
      return 0;
    }
    case WM_LBUTTONDOWN: {
      POINT pt{};
      GetCursorPos(&pt);
      g_picker_state.selected_hwnd = FindTopWindowAtPoint(
          pt, g_picker_state.app_hwnd, g_picker_state.overlay_hwnd,
          g_picker_state.highlight_hwnd);
      g_picker_state.done = true;
      return 0;
    }
    case WM_RBUTTONDOWN:
      g_picker_state.selected_hwnd = nullptr;
      g_picker_state.done = true;
      return 0;
    case WM_KEYDOWN:
      if (wparam == VK_ESCAPE) {
        g_picker_state.selected_hwnd = nullptr;
        g_picker_state.done = true;
      }
      return 0;
    case WM_CANCELMODE:
      g_picker_state.selected_hwnd = nullptr;
      g_picker_state.done = true;
      return 0;
    case WM_ACTIVATE:
      if (LOWORD(wparam) == WA_INACTIVE) {
        g_picker_state.selected_hwnd = nullptr;
        g_picker_state.done = true;
      }
      return 0;
  }
  return DefWindowProcW(hwnd, msg, wparam, lparam);
}

}  // namespace

HWND SelectWindowInteractively(HWND app_hwnd) {
  static bool picker_active = false;
  if (picker_active) {
    return nullptr;
  }
  picker_active = true;
  struct PickerActiveGuard {
    bool& flag;
    ~PickerActiveGuard() { flag = false; }
  } active_guard{picker_active};

  HINSTANCE hinst = GetModuleHandle(nullptr);

  static bool classes_registered = false;
  if (!classes_registered) {
    WNDCLASSEXW overlay_cls{};
    overlay_cls.cbSize = sizeof(WNDCLASSEXW);
    overlay_cls.lpfnWndProc = OverlayWndProc;
    overlay_cls.hInstance = hinst;
    overlay_cls.hCursor = LoadCursor(nullptr, IDC_CROSS);
    overlay_cls.lpszClassName = L"SnapCraftWindowPickerOverlay";
    RegisterClassExW(&overlay_cls);

    WNDCLASSEXW highlight_cls{};
    highlight_cls.cbSize = sizeof(WNDCLASSEXW);
    highlight_cls.lpfnWndProc = HighlightWndProc;
    highlight_cls.hInstance = hinst;
    highlight_cls.lpszClassName = L"SnapCraftWindowPickerHighlight";
    RegisterClassExW(&highlight_cls);

    classes_registered = true;
  }

  g_picker_state = WindowPickerState{};
  g_picker_state.app_hwnd = app_hwnd;

  int vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
  int vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
  int vw = GetSystemMetrics(SM_CXVIRTUALSCREEN);
  int vh = GetSystemMetrics(SM_CYVIRTUALSCREEN);

  HWND highlight_hwnd = CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_TRANSPARENT |
          WS_EX_NOACTIVATE,
      L"SnapCraftWindowPickerHighlight", L"", WS_POPUP, 0, 0, 0, 0, nullptr,
      nullptr, hinst, nullptr);
  if (highlight_hwnd) {
    SetLayeredWindowAttributes(highlight_hwnd, RGB(0, 0, 0), 235,
                               LWA_COLORKEY | LWA_ALPHA);
  }
  g_picker_state.highlight_hwnd = highlight_hwnd;

  HWND overlay_hwnd = CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED,
      L"SnapCraftWindowPickerOverlay", L"", WS_POPUP | WS_VISIBLE, vx, vy, vw,
      vh, nullptr, nullptr, hinst, nullptr);
  if (!overlay_hwnd) {
    if (highlight_hwnd) {
      DestroyWindow(highlight_hwnd);
    }
    return nullptr;
  }
  SetLayeredWindowAttributes(overlay_hwnd, 0, 1, LWA_ALPHA);
  g_picker_state.overlay_hwnd = overlay_hwnd;

  SetForegroundWindow(overlay_hwnd);
  SetFocus(overlay_hwnd);

  POINT init_pt{};
  GetCursorPos(&init_pt);
  UpdateHoveredHighlight(init_pt);

  MSG msg{};
  while (!g_picker_state.done) {
    BOOL gm = GetMessageW(&msg, nullptr, 0, 0);
    if (gm <= 0) {
      if (gm == 0) {
        PostQuitMessage(static_cast<int>(msg.wParam));
      }
      break;
    }
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }

  if (highlight_hwnd) {
    ShowWindow(highlight_hwnd, SW_HIDE);
    DestroyWindow(highlight_hwnd);
  }
  if (overlay_hwnd) {
    ShowWindow(overlay_hwnd, SW_HIDE);
    DestroyWindow(overlay_hwnd);
  }
  DwmFlush();

  return g_picker_state.selected_hwnd;
}

// 선택한 창을 임시 최상단(TOPMOST)으로 올려 다른 창에 가려진 부분 없이 캡처한 뒤 PNG로 저장합니다.
bool CaptureSelectedWindowToPng(HWND target_hwnd,
                                const std::wstring& output_path) {
  if (target_hwnd == nullptr || !IsWindow(target_hwnd)) {
    return false;
  }

  // Bring the selected window to the very front so no other window overlaps it.
  LONG orig_ex_style = GetWindowLongW(target_hwnd, GWL_EXSTYLE);
  bool was_topmost = (orig_ex_style & WS_EX_TOPMOST) != 0;

  HWND fg_hwnd = GetForegroundWindow();
  DWORD fg_thread =
      fg_hwnd ? GetWindowThreadProcessId(fg_hwnd, nullptr) : 0;
  DWORD cur_thread = GetCurrentThreadId();
  if (fg_thread != 0 && fg_thread != cur_thread) {
    AttachThreadInput(cur_thread, fg_thread, TRUE);
  }
  BringWindowToTop(target_hwnd);
  SetForegroundWindow(target_hwnd);
  if (fg_thread != 0 && fg_thread != cur_thread) {
    AttachThreadInput(cur_thread, fg_thread, FALSE);
  }

  SetWindowPos(target_hwnd, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
  UpdateWindow(target_hwnd);
  DwmFlush();
  Sleep(100);

  RECT ext_rect{};
  if (!GetVisibleWindowBounds(target_hwnd, &ext_rect)) {
    if (!was_topmost) {
      SetWindowPos(target_hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
    return false;
  }

  // Clamp capture rectangle to virtual screen bounds
  int vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
  int vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
  int vw = GetSystemMetrics(SM_CXVIRTUALSCREEN);
  int vh = GetSystemMetrics(SM_CYVIRTUALSCREEN);

  int left = std::max<int>(ext_rect.left, vx);
  int top = std::max<int>(ext_rect.top, vy);
  int right = std::min<int>(ext_rect.right, vx + vw);
  int bottom = std::min<int>(ext_rect.bottom, vy + vh);
  int width = right - left;
  int height = bottom - top;

  if (width <= 4 || height <= 4) {
    if (!was_topmost) {
      SetWindowPos(target_hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
    return false;
  }

  HDC hdc_screen = GetDC(nullptr);
  HDC hdc_mem = hdc_screen ? CreateCompatibleDC(hdc_screen) : nullptr;
  HBITMAP hbitmap =
      hdc_screen ? CreateCompatibleBitmap(hdc_screen, width, height) : nullptr;
  bool blt_ok = false;
  if (hdc_screen && hdc_mem && hbitmap) {
    HGDIOBJ old_obj = SelectObject(hdc_mem, hbitmap);
    blt_ok = BitBlt(hdc_mem, 0, 0, width, height, hdc_screen, left, top,
                    SRCCOPY | CAPTUREBLT) != FALSE;
    SelectObject(hdc_mem, old_obj);
  }
  if (hdc_mem) DeleteDC(hdc_mem);
  if (hdc_screen) ReleaseDC(nullptr, hdc_screen);

  if (!was_topmost) {
    SetWindowPos(target_hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  }

  if (!blt_ok || !hbitmap) {
    if (hbitmap) DeleteObject(hbitmap);
    return false;
  }

  CImage image;
  image.Attach(hbitmap);
  HRESULT hr = image.Save(output_path.c_str(), Gdiplus::ImageFormatPNG);
  image.Detach();
  DeleteObject(hbitmap);

  return SUCCEEDED(hr);
}
