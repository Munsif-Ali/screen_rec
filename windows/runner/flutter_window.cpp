#include "flutter_window.h"

#include <optional>
#include <chrono>
#include <cstring>
#include <filesystem>
#include <sstream>
#include <thread>
#include <vector>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <shellapi.h>
#include <algorithm>
#include <dwmapi.h>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

static std::string Utf8(const std::wstring& value);

namespace {
constexpr UINT kTrayMessage = WM_APP + 10;
constexpr UINT kTrayIcon = 1;
constexpr int kScreenshotHotkey = 100;
constexpr int kRecordingHotkey = 101;
constexpr int kOpenHotkey = 102;
constexpr UINT kHotkeyModifiers = MOD_CONTROL | MOD_ALT | MOD_NOREPEAT;

NOTIFYICONDATA TrayIcon(HWND window) {
  NOTIFYICONDATA icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = window;
  icon.uID = kTrayIcon;
  return icon;
}

void SetTaskbarVisible(HWND window, bool visible) {
  const LONG_PTR style = GetWindowLongPtr(window, GWL_EXSTYLE);
  const LONG_PTR next = visible
      ? (style & ~WS_EX_TOOLWINDOW) | WS_EX_APPWINDOW
      : (style & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW;
  if (next == style) return;

  // Explorer reevaluates taskbar eligibility when the window is shown.
  const bool was_visible = IsWindowVisible(window) != FALSE;
  if (was_visible) ShowWindow(window, SW_HIDE);
  SetWindowLongPtr(window, GWL_EXSTYLE, next);
  SetWindowPos(window, nullptr, 0, 0, 0, 0, SWP_NOSIZE | SWP_NOMOVE |
               SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  if (was_visible) ShowWindow(window, SW_SHOWNOACTIVATE);
}

std::wstring Wide(const std::string& value) {
  const int length = MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, nullptr, 0);
  if (!length) return {};
  std::wstring result(length, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, result.data(), length);
  result.pop_back();
  return result;
}

RECT DesktopBounds() {
  const LONG x = GetSystemMetrics(SM_XVIRTUALSCREEN);
  const LONG y = GetSystemMetrics(SM_YVIRTUALSCREEN);
  return {x, y, x + GetSystemMetrics(SM_CXVIRTUALSCREEN),
          y + GetSystemMetrics(SM_CYVIRTUALSCREEN)};
}

struct Selection {
  bool window;
  bool dragging = false;
  POINT start{};
  RECT bounds{};
  HDC snapshot = nullptr;
  HWND target = nullptr;
};

HWND WindowAtPoint(HWND picker, POINT cursor) {
  for (HWND window = GetTopWindow(nullptr); window;
       window = GetWindow(window, GW_HWNDNEXT)) {
    if (window == picker || window == GetShellWindow() ||
        !IsWindowVisible(window) || IsIconic(window)) continue;
    DWORD cloaked = 0;
    DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked, sizeof(cloaked));
    RECT bounds{};
    if (!cloaked && GetWindowRect(window, &bounds) && PtInRect(&bounds, cursor)) {
      return window;
    }
  }
  return nullptr;
}

class DesktopSnapshot {
 public:
  explicit DesktopSnapshot(const RECT& desktop) {
    HDC screen = GetDC(nullptr);
    if (!screen) return;
    dc_ = CreateCompatibleDC(screen);
    const int width = desktop.right - desktop.left;
    const int height = desktop.bottom - desktop.top;
    bitmap_ = CreateCompatibleBitmap(screen, width, height);
    if (dc_ && bitmap_) {
      previous_ = SelectObject(dc_, bitmap_);
      ready_ = previous_ && BitBlt(dc_, 0, 0, width, height, screen,
                                   desktop.left, desktop.top, SRCCOPY | CAPTUREBLT);
    }
    ReleaseDC(nullptr, screen);
  }
  ~DesktopSnapshot() {
    if (previous_) SelectObject(dc_, previous_);
    if (bitmap_) DeleteObject(bitmap_);
    if (dc_) DeleteDC(dc_);
  }
  HDC get() const { return ready_ ? dc_ : nullptr; }

 private:
  HDC dc_ = nullptr;
  HBITMAP bitmap_ = nullptr;
  HGDIOBJ previous_ = nullptr;
  bool ready_ = false;
};

void PaintMagnifier(HWND window, HDC dc, HDC snapshot, POINT cursor,
                    const RECT& client) {
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  POINT screen_cursor = cursor;
  ClientToScreen(window, &screen_cursor);
  RECT placement = client;
  if (GetMonitorInfo(MonitorFromPoint(screen_cursor, MONITOR_DEFAULTTONEAREST),
                     &monitor)) {
    placement = monitor.rcMonitor;
    MapWindowPoints(HWND_DESKTOP, window,
                    reinterpret_cast<POINT*>(&placement), 2);
  }
  constexpr LONG kSample = 25;
  constexpr LONG kZoom = 5;
  constexpr LONG kSize = kSample * kZoom;
  constexpr LONG kGap = 28;
  if (placement.right - placement.left < kSize ||
      placement.bottom - placement.top < kSize ||
      client.right < kSample || client.bottom < kSample) return;
  const LONG x = std::clamp(
      cursor.x + kGap + kSize <= placement.right ? cursor.x + kGap
                                                 : cursor.x - kGap - kSize,
      placement.left, placement.right - kSize);
  const LONG y = std::clamp(
      cursor.y + kGap + kSize <= placement.bottom ? cursor.y + kGap
                                                  : cursor.y - kGap - kSize,
      placement.top, placement.bottom - kSize);
  const LONG source_x = std::clamp(cursor.x - kSample / 2, 0L, client.right - kSample);
  const LONG source_y = std::clamp(cursor.y - kSample / 2, 0L, client.bottom - kSample);
  SetStretchBltMode(dc, COLORONCOLOR);
  HRGN lens = CreateEllipticRgn(x, y, x + kSize, y + kSize);
  const int saved = SaveDC(dc);
  if (!lens || !saved) {
    if (lens) DeleteObject(lens);
    if (saved) RestoreDC(dc, saved);
    return;
  }
  ExtSelectClipRgn(dc, lens, RGN_AND);
  StretchBlt(dc, x, y, kSize, kSize, snapshot, source_x, source_y,
             kSample, kSample, SRCCOPY);
  const LONG pixel_x = x + (cursor.x - source_x) * kZoom;
  const LONG pixel_y = y + (cursor.y - source_y) * kZoom;
  RECT pixel{pixel_x - 1, pixel_y - 1, pixel_x + kZoom + 1, pixel_y + kZoom + 1};
  FrameRect(dc, &pixel, static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
  InflateRect(&pixel, -1, -1);
  FrameRect(dc, &pixel, static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH)));
  RestoreDC(dc, saved);
  FrameRgn(dc, lens, static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)), 3, 3);
  FrameRgn(dc, lens, static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH)), 1, 1);
  DeleteObject(lens);
}

void PaintRuler(HDC dc, const RECT& selection, const RECT& client,
                bool horizontal) {
  const LONG length = horizontal ? selection.right - selection.left
                                 : selection.bottom - selection.top;
  if (length <= 0) return;
  const auto label = std::to_wstring(length) + L" px";
  const auto label_length = static_cast<int>(label.size());
  SIZE text{};
  GetTextExtentPoint32(dc, label.c_str(), label_length, &text);
  constexpr LONG gap = 8;
  constexpr LONG padding = 4;
  const LONG band = horizontal ? text.cy : text.cx;
  const LONG near_edge = horizontal ? selection.top : selection.left;
  const LONG far_edge = horizontal ? selection.bottom : selection.right;
  const LONG axis_start = horizontal ? selection.left : selection.top;
  const LONG direction = near_edge >= band + 2 * gap + 2 * padding ? -1 : 1;
  const LONG edge = direction < 0 ? near_edge : far_edge;
  const LONG ruler = edge + direction * gap;
  const LONG step = std::max(5L, ((length + 79) / 80) * 5);
  const auto previous = SelectObject(dc, GetStockObject(WHITE_PEN));
  if (horizontal) {
    MoveToEx(dc, axis_start, ruler, nullptr);
    LineTo(dc, axis_start + length, ruler);
  } else {
    MoveToEx(dc, ruler, axis_start, nullptr);
    LineTo(dc, ruler, axis_start + length);
  }
  for (LONG position = 0; position <= length; position += step) {
    const LONG tick = (position % (step * 5) == 0 ? 6 : 3) * direction;
    if (horizontal) {
      MoveToEx(dc, axis_start + position, ruler, nullptr);
      LineTo(dc, axis_start + position, ruler + tick);
    } else {
      MoveToEx(dc, ruler, axis_start + position, nullptr);
      LineTo(dc, ruler + tick, axis_start + position);
    }
  }
  SelectObject(dc, previous);

  const LONG label_width = text.cx + 2 * padding;
  const LONG label_height = text.cy + 2 * padding;
  const LONG desired_x = horizontal ? axis_start + (length - label_width) / 2
      : (direction < 0 ? ruler - gap - label_width : ruler + gap);
  const LONG desired_y = horizontal
      ? (direction < 0 ? ruler - gap - label_height : ruler + gap)
      : axis_start + (length - label_height) / 2;
  const LONG x = std::clamp(desired_x, 0L, std::max(0L, client.right - label_width));
  const LONG y = std::clamp(desired_y, 0L, std::max(0L, client.bottom - label_height));
  RECT background{x, y, x + label_width, y + label_height};
  FillRect(dc, &background, static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
  TextOut(dc, x + padding, y + padding, label.c_str(), label_length);
}

LRESULT CALLBACK PickerProc(HWND hwnd, UINT message, WPARAM key, LPARAM data) {
  if (message == WM_NCCREATE) {
    auto* create = reinterpret_cast<CREATESTRUCT*>(data);
    SetWindowLongPtr(hwnd, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  }
  auto* selection = reinterpret_cast<Selection*>(
      GetWindowLongPtr(hwnd, GWLP_USERDATA));
  if (!selection) return DefWindowProc(hwnd, message, key, data);
  POINT cursor{};
  GetCursorPos(&cursor);
  switch (message) {
    case WM_KEYDOWN:
      if (key == VK_ESCAPE) DestroyWindow(hwnd);
      return 0;
    case WM_RBUTTONDOWN:
      DestroyWindow(hwnd);
      return 0;
    case WM_LBUTTONDOWN:
      selection->start = cursor;
      selection->dragging = true;
      SetCapture(hwnd);
      return 0;
    case WM_MOUSEMOVE:
      InvalidateRect(hwnd, nullptr, FALSE);
      return 0;
    case WM_LBUTTONUP:
      if (!selection->dragging) return 0;
      ReleaseCapture();
      if (selection->window) {
        selection->target = WindowAtPoint(hwnd, cursor);
        if (selection->target) GetWindowRect(selection->target, &selection->bounds);
      } else {
        selection->bounds = {std::min(selection->start.x, cursor.x),
                             std::min(selection->start.y, cursor.y),
                             std::max(selection->start.x, cursor.x),
                             std::max(selection->start.y, cursor.y)};
      }
      DestroyWindow(hwnd);
      return 0;
    case WM_PAINT: {
      PAINTSTRUCT paint{};
      HDC dc = BeginPaint(hwnd, &paint);
      RECT client{};
      GetClientRect(hwnd, &client);
      if (selection->snapshot) {
        BitBlt(dc, 0, 0, client.right, client.bottom, selection->snapshot,
               0, 0, SRCCOPY);
      } else {
        FillRect(dc, &client, static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
      }
      SetBkMode(dc, TRANSPARENT);
      SetTextColor(dc, RGB(255, 255, 255));
      if (selection->window) {
        RECT outline{};
        HWND target = WindowAtPoint(hwnd, cursor);
        if (target && GetWindowRect(target, &outline)) {
          MapWindowPoints(HWND_DESKTOP, hwnd, reinterpret_cast<POINT*>(&outline), 2);
          FrameRect(dc, &outline, static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH)));
        }
      }
      if (!selection->window) {
        ScreenToClient(hwnd, &cursor);
        const auto previous = SelectObject(dc, GetStockObject(BLACK_PEN));
        MoveToEx(dc, client.left, cursor.y + 1, nullptr);
        LineTo(dc, client.right, cursor.y + 1);
        MoveToEx(dc, cursor.x + 1, client.top, nullptr);
        LineTo(dc, cursor.x + 1, client.bottom);
        SelectObject(dc, GetStockObject(WHITE_PEN));
        MoveToEx(dc, client.left, cursor.y, nullptr);
        LineTo(dc, client.right, cursor.y);
        MoveToEx(dc, cursor.x, client.top, nullptr);
        LineTo(dc, cursor.x, client.bottom);
        SelectObject(dc, previous);
      }
      if (selection->dragging && !selection->window) {
        POINT start = selection->start;
        ScreenToClient(hwnd, &start);
        RECT box{std::min(start.x, cursor.x), std::min(start.y, cursor.y),
                 std::max(start.x, cursor.x), std::max(start.y, cursor.y)};
        FrameRect(dc, &box, static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH)));
        PaintRuler(dc, box, client, true);
        PaintRuler(dc, box, client, false);
      }
      if (selection->snapshot) {
        PaintMagnifier(hwnd, dc, selection->snapshot, cursor, client);
      }
      client.top = 24;
      DrawText(dc, selection->window ? L"Click a window  |  Esc to cancel"
                                     : L"Drag to select an area  |  Esc to cancel",
               -1, &client, DT_CENTER | DT_SINGLELINE);
      EndPaint(hwnd, &paint);
      return 0;
    }
  }
  return DefWindowProc(hwnd, message, key, data);
}

RECT PickBounds(bool window, HWND* target) {
  Selection selection{window};
  const RECT desktop = DesktopBounds();
  std::optional<DesktopSnapshot> snapshot;
  if (!window) {
    DwmFlush();
    snapshot.emplace(desktop);
    selection.snapshot = snapshot->get();
  }
  const HINSTANCE instance = GetModuleHandle(nullptr);
  WNDCLASS wc{};
  wc.lpfnWndProc = PickerProc;
  wc.hInstance = instance;
  wc.hCursor = LoadCursor(nullptr, IDC_CROSS);
  wc.lpszClassName = L"FreeRecCapturePicker";
  RegisterClass(&wc);
  HWND picker = CreateWindowEx(WS_EX_TOPMOST | WS_EX_LAYERED | WS_EX_TOOLWINDOW,
      wc.lpszClassName, L"", WS_POPUP, desktop.left, desktop.top,
      desktop.right - desktop.left, desktop.bottom - desktop.top,
      nullptr, nullptr, instance, &selection);
  if (!picker) return {};
  SetLayeredWindowAttributes(picker, 0, selection.snapshot ? 255 : 100, LWA_ALPHA);
  ShowWindow(picker, SW_SHOW);
  SetForegroundWindow(picker);
  MSG message{};
  while (IsWindow(picker)) {
    const BOOL status = GetMessage(&message, nullptr, 0, 0);
    if (status <= 0) {
      DestroyWindow(picker);
      if (status == 0) PostQuitMessage(static_cast<int>(message.wParam));
      break;
    }
    TranslateMessage(&message);
    DispatchMessage(&message);
  }
  RECT clipped{};
  *target = selection.target;
  if (selection.target) return selection.bounds;
  IntersectRect(&clipped, &desktop, &selection.bounds);
  return clipped;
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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  LONG style = GetWindowLong(GetHandle(), GWL_STYLE);
  style &= ~(WS_CAPTION | WS_THICKFRAME | WS_MAXIMIZEBOX);
  SetWindowLong(GetHandle(), GWL_STYLE, style);
  SetTaskbarVisible(GetHandle(), true);
  SetWindowPos(GetHandle(), HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED);

  auto tray_icon = TrayIcon(GetHandle());
  tray_icon.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  tray_icon.uCallbackMessage = kTrayMessage;
  tray_icon.hIcon = LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  wcscpy_s(tray_icon.szTip, L"FreeRec");
  tray_icon_added_ = Shell_NotifyIcon(NIM_ADD, &tray_icon) != FALSE;

  capture_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "freerec/windows",
      &flutter::StandardMethodCodec::GetInstance());
  capture_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    if (method == "minimize" || method == "showShortcuts" ||
        method == "hideShortcuts") {
      if (!IsRectEmpty(&preview_restore_bounds_)) {
        result->Success();
        return;
      }
      if (!dock_dragging_ && (method == "minimize" || docked_)) {
        DockPanel(method == "showShortcuts");
      }
      result->Success();
    } else if (method == "setTabPinned") {
      const auto* pinned = call.arguments()
          ? std::get_if<bool>(call.arguments()) : nullptr;
      if (pinned) tab_pinned_ = *pinned;
      result->Success();
    } else if (method == "openPreview") {
      HWND window = GetHandle();
      GetWindowRect(window, &preview_restore_bounds_);
      SetTaskbarVisible(window, true);
      MONITORINFO monitor{};
      monitor.cbSize = sizeof(monitor);
      if (GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                         &monitor)) {
        const RECT work = monitor.rcWork;
        const int margin = MulDiv(24, GetDpiForWindow(window), 96);
        SetWindowPos(window, HWND_TOPMOST, work.left + margin, work.top + margin,
                     work.right - work.left - 2 * margin,
                     work.bottom - work.top - 2 * margin, 0);
      }
      result->Success();
    } else if (method == "closePreview") {
      const RECT bounds = preview_restore_bounds_;
      if (!IsRectEmpty(&bounds)) {
        SetWindowPos(GetHandle(), HWND_TOPMOST, bounds.left, bounds.top,
                     bounds.right - bounds.left, bounds.bottom - bounds.top, 0);
        preview_restore_bounds_ = {};
        SetTaskbarVisible(GetHandle(), !docked_);
      }
      result->Success();
    } else if (method == "notify") {
      const auto* args = call.arguments()
          ? std::get_if<flutter::EncodableList>(call.arguments()) : nullptr;
      if (tray_icon_added_ && args && args->size() == 3) {
        const auto* title = std::get_if<std::string>(&(*args)[0]);
        const auto* message = std::get_if<std::string>(&(*args)[1]);
        const auto* path = std::get_if<std::string>(&(*args)[2]);
        if (title && message && path) {
          auto icon = TrayIcon(GetHandle());
          icon.uFlags = NIF_INFO;
          icon.dwInfoFlags = path->empty() ? NIIF_WARNING : NIIF_INFO;
          wcsncpy_s(icon.szInfoTitle, Wide(*title).c_str(), _TRUNCATE);
          wcsncpy_s(icon.szInfo, Wide(*message).c_str(), _TRUNCATE);
          if (Shell_NotifyIcon(NIM_MODIFY, &icon)) notification_path_ = Wide(*path);
        }
      }
      result->Success();
    } else if (method == "screenshotSavePath") {
      try {
        result->Success(flutter::EncodableValue(Utf8(CapturePath(L"png"))));
      } catch (const std::filesystem::filesystem_error&) {
        result->Error("save_path", "Could not open the FreeRec screenshots folder.");
      }
    } else if (method == "copyScreenshot") {
      const auto* bytes = call.arguments()
          ? std::get_if<std::vector<uint8_t>>(call.arguments()) : nullptr;
      if (!bytes || bytes->size() < sizeof(BITMAPINFOHEADER)) {
        result->Error("clipboard", "Invalid screenshot data.");
        return;
      }
      HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, bytes->size());
      void* data = memory ? GlobalLock(memory) : nullptr;
      if (!data) {
        if (memory) GlobalFree(memory);
        result->Error("clipboard", "Could not allocate clipboard data.");
        return;
      }
      memcpy(data, bytes->data(), bytes->size());
      GlobalUnlock(memory);
      bool copied = false;
      if (OpenClipboard(GetHandle())) {
        copied = EmptyClipboard() && SetClipboardData(CF_DIB, memory);
        CloseClipboard();
      }
      if (copied) {
        result->Success();
      } else {
        GlobalFree(memory);
        result->Error("clipboard", "Could not copy the image. Try again.");
      }
    } else if (method == "expand") {
      RestorePanel();
      result->Success();
    } else if (method == "close") {
      PostMessage(GetHandle(), WM_CLOSE, 0, 0); result->Success();
    } else if (method == "startDrag") {
      POINT cursor{};
      GetCursorPos(&cursor);
      const bool moving_tab = docked_ && IsRectEmpty(&preview_restore_bounds_);
      dock_dragging_ = moving_tab;
      ReleaseCapture();
      SendMessage(GetHandle(), WM_NCLBUTTONDOWN, HTCAPTION,
                  MAKELPARAM(cursor.x, cursor.y));
      dock_dragging_ = false;
      if (moving_tab) {
        RECT moved{};
        if (GetWindowRect(GetHandle(), &moved)) {
          dock_position_ = {moved.right, moved.top};
          has_dock_position_ = true;
        }
      }
      result->Success();
    } else if (method == "takeScreenshot" || method == "startRecording") {
      const auto* source = call.arguments()
          ? std::get_if<std::string>(call.arguments()) : nullptr;
      const auto* options = call.arguments()
          ? std::get_if<flutter::EncodableList>(call.arguments()) : nullptr;
      const std::string* microphone = nullptr;
      if (options && options->size() == 2) {
        source = std::get_if<std::string>(&(*options)[0]);
        microphone = std::get_if<std::string>(&(*options)[1]);
      }
      ShowWindow(GetHandle(), SW_HIDE);
      HWND target = nullptr;
      const RECT bounds = !source || *source == "screen"
          ? DesktopBounds() : PickBounds(*source == "window", &target);
      if (bounds.right - bounds.left < 2 || bounds.bottom - bounds.top < 2) {
        ShowWindow(GetHandle(), SW_SHOW);
        result->Success();
      } else if (method == "takeScreenshot") {
        CaptureScreenshot(bounds, target, std::move(result));
      } else {
        StartRecording(bounds, target, microphone ? Wide(*microphone) : L"",
                       std::move(result));
        ShowWindow(GetHandle(), SW_SHOW);
      }
    } else if (method == "stopRecording") {
      StopRecording(std::move(result));
    } else {
      result->NotImplemented();
    }
  });

  RegisterHotKey(GetHandle(), kScreenshotHotkey, kHotkeyModifiers, VK_F9);
  RegisterHotKey(GetHandle(), kRecordingHotkey, kHotkeyModifiers, VK_F10);
  RegisterHotKey(GetHandle(), kOpenHotkey, kHotkeyModifiers, VK_F11);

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
  if (tray_icon_added_) {
    auto icon = TrayIcon(GetHandle());
    Shell_NotifyIcon(NIM_DELETE, &icon);
    tray_icon_added_ = false;
  }
  if (recording_input_) {
    DWORD written = 0;
    WriteFile(recording_input_, "q\n", 2, &written, nullptr);
    CloseHandle(recording_input_);
    recording_input_ = nullptr;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::DockPanel(bool show_shortcuts) {
  HWND window = GetHandle();
  if (!docked_) GetWindowRect(window, &expanded_bounds_);
  const HMONITOR target_monitor = has_dock_position_
      ? MonitorFromPoint({dock_position_.x - 1, dock_position_.y}, MONITOR_DEFAULTTONEAREST)
      : MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  if (!GetMonitorInfo(target_monitor, &monitor)) return;
  if (!docked_) {
    docked_ = true;
  }
  const RECT work = monitor.rcWork;
  const UINT dpi = GetDpiForWindow(window);
  const bool branded = show_shortcuts || tab_pinned_;
  const int width = std::min(MulDiv(show_shortcuts ? 164 : branded ? 26 : 34, dpi, 96),
                             static_cast<int>(work.right - work.left));
  const int height = std::min(MulDiv(branded ? 126 : 34, dpi, 96),
                              static_cast<int>(work.bottom - work.top));
  const LONG right = has_dock_position_ ? dock_position_.x : work.right;
  const LONG left = std::clamp(right - width, work.left, work.right - width);
  const LONG top = std::clamp(has_dock_position_ ? dock_position_.y : expanded_bounds_.top, work.top,
                              work.bottom - height);
  SetWindowPos(window, HWND_TOPMOST, left, top,
               width, height, SWP_NOACTIVATE);
  SetTaskbarVisible(window, false);
}

void FlutterWindow::RestorePanel() {
  HWND window = GetHandle();
  if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
  if (docked_ && IsRectEmpty(&preview_restore_bounds_)) {
    docked_ = false;
    const RECT bounds = expanded_bounds_;
    SetWindowPos(window, HWND_TOPMOST, bounds.left, bounds.top,
                 bounds.right - bounds.left, bounds.bottom - bounds.top,
                 SWP_SHOWWINDOW);
    SetTaskbarVisible(window, true);
  }
  SetForegroundWindow(window);
}

static std::string Utf8(const std::wstring& value) {
  if (value.empty()) return {};
  int size = WideCharToMultiByte(CP_UTF8, 0, value.c_str(), -1, nullptr, 0, nullptr, nullptr);
  std::string result(size, 0);
  WideCharToMultiByte(CP_UTF8, 0, value.c_str(), -1, result.data(), size, nullptr, nullptr);
  result.pop_back();
  return result;
}

std::wstring FlutterWindow::CapturePath(const wchar_t* extension) {
  PWSTR pictures = nullptr;
  std::filesystem::path folder;
  if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Pictures, KF_FLAG_CREATE, nullptr, &pictures))) {
    folder = std::filesystem::path(pictures) / L"FreeRec";
    CoTaskMemFree(pictures);
  } else {
    folder = std::filesystem::temp_directory_path() / L"FreeRec";
  }
  std::filesystem::create_directories(folder);
  SYSTEMTIME now; GetLocalTime(&now);
  wchar_t name[96];
  swprintf_s(name, L"Capture_%04d-%02d-%02d_%02d-%02d-%02d-%03d.%ls",
             now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute,
             now.wSecond, now.wMilliseconds, extension);
  return (folder / name).wstring();
}

void FlutterWindow::CaptureScreenshot(
    RECT bounds,
    HWND target,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  ShowWindow(GetHandle(), SW_HIDE);
  std::this_thread::sleep_for(std::chrono::milliseconds(150));
  const int x = bounds.left, y = bounds.top;
  const int width = bounds.right - bounds.left, height = bounds.bottom - bounds.top;
  HDC screen = GetDC(nullptr), memory = CreateCompatibleDC(screen);
  HBITMAP bitmap = CreateCompatibleBitmap(screen, width, height);
  HGDIOBJ old = SelectObject(memory, bitmap);
  HDC source = target ? GetWindowDC(target) : screen;
  BOOL copied = target && PrintWindow(target, memory, PW_RENDERFULLCONTENT);
  if (!copied && source) {
    copied = BitBlt(memory, 0, 0, width, height, source,
                    target ? 0 : x, target ? 0 : y, SRCCOPY | CAPTUREBLT);
  }
  if (target && source) ReleaseDC(target, source);
  BITMAPINFOHEADER info{};
  info.biSize = sizeof(info); info.biWidth = width; info.biHeight = height;
  info.biPlanes = 1; info.biBitCount = 32; info.biCompression = BI_RGB;
  const DWORD bytes = width * height * 4;
  BITMAPFILEHEADER header{};
  header.bfType = 0x4D42;
  header.bfOffBits = sizeof(header) + sizeof(info);
  header.bfSize = header.bfOffBits + bytes;
  std::vector<uint8_t> image(header.bfSize);
  SelectObject(memory, old);
  const int rows = GetDIBits(memory, bitmap, 0, height,
      image.data() + header.bfOffBits, reinterpret_cast<BITMAPINFO*>(&info),
      DIB_RGB_COLORS);
  DeleteObject(bitmap); DeleteDC(memory); ReleaseDC(nullptr, screen);
  ShowWindow(GetHandle(), SW_SHOW); SetForegroundWindow(GetHandle());
  if (!copied || rows != height) {
    result->Error("capture_failed", "Windows could not capture the screenshot.");
    return;
  }
  memcpy(image.data(), &header, sizeof(header));
  memcpy(image.data() + sizeof(header), &info, sizeof(info));
  result->Success(flutter::EncodableValue(std::move(image)));
}

void FlutterWindow::StartRecording(
    RECT bounds,
    HWND target,
    const std::wstring& mic,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (recording_process_.hProcess) {
    result->Error("already_recording", "A recording is already running."); return;
  }
  recording_path_ = CapturePath(L"mp4");
  SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
  HANDLE read_pipe = nullptr;
  if (!CreatePipe(&read_pipe, &recording_input_, &security, 0)) {
    result->Error("pipe_failed", "Could not start the recording engine."); return;
  }
  SetHandleInformation(recording_input_, HANDLE_FLAG_INHERIT, 0);
  const std::wstring source = target
      ? L" -i hwnd=" + std::to_wstring(reinterpret_cast<UINT_PTR>(target))
      : L" -offset_x " + std::to_wstring(bounds.left) +
                         L" -offset_y " + std::to_wstring(bounds.top) +
                         L" -video_size " + std::to_wstring(bounds.right - bounds.left) +
                         L"x" + std::to_wstring(bounds.bottom - bounds.top) +
                         L" -i desktop";
  const std::wstring audio = mic.empty() ? L""
      : L" -thread_queue_size 512 -f dshow -i \"audio=" + mic +
        L"\" -map 0:v -map 1:a -c:a aac -af aresample=async=1";
  std::wstring command = L"ffmpeg -n -f gdigrab -framerate 30 -draw_mouse 1" +
                         source + audio + L" -vf pad=ceil(iw/2)*2:ceil(ih/2)*2 "
                         L"-c:v libx264 -preset ultrafast -crf 23 -pix_fmt yuv420p \"" + recording_path_ + L"\"";
  std::vector<wchar_t> buffer(command.begin(), command.end()); buffer.push_back(0);
  STARTUPINFO startup{}; startup.cb = sizeof(startup); startup.dwFlags = STARTF_USESTDHANDLES;
  HANDLE output = CreateFile(L"NUL", GENERIC_WRITE, FILE_SHARE_WRITE, &security,
                             OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  startup.hStdInput = read_pipe;
  startup.hStdOutput = output;
  startup.hStdError = output;
  ZeroMemory(&recording_process_, sizeof(recording_process_));
  BOOL started = CreateProcess(nullptr, buffer.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW,
                               nullptr, nullptr, &startup, &recording_process_);
  CloseHandle(read_pipe);
  if (output != INVALID_HANDLE_VALUE) CloseHandle(output);
  if (!started) {
    CloseHandle(recording_input_); recording_input_ = nullptr;
    result->Error("ffmpeg_missing", "Video recording needs FFmpeg. Install FFmpeg and make sure ffmpeg.exe is available in PATH.");
    return;
  }
  if (WaitForSingleObject(recording_process_.hProcess, 350) == WAIT_OBJECT_0) {
    CloseHandle(recording_input_);
    recording_input_ = nullptr;
    CloseHandle(recording_process_.hThread);
    CloseHandle(recording_process_.hProcess);
    recording_process_ = {};
    result->Error("encoder_failed", "FFmpeg could not start desktop recording.");
    return;
  }
  result->Success(flutter::EncodableValue(Utf8(recording_path_)));
}

void FlutterWindow::StopRecording(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (!recording_process_.hProcess) {
    result->Error("not_recording", "No recording is running."); return;
  }
  if (recording_input_) {
    DWORD written = 0;
    WriteFile(recording_input_, "q\n", 2, &written, nullptr);
    CloseHandle(recording_input_);
    recording_input_ = nullptr;
  }
  if (WaitForSingleObject(recording_process_.hProcess, 3000) != WAIT_OBJECT_0) {
    result->Error("encoder_wait", "Recording is still saving. Try Stop again.");
    return;
  }
  DWORD exit_code = 1;
  GetExitCodeProcess(recording_process_.hProcess, &exit_code);
  CloseHandle(recording_process_.hThread); CloseHandle(recording_process_.hProcess);
  ZeroMemory(&recording_process_, sizeof(recording_process_));
  std::error_code error;
  if (exit_code != 0 || std::filesystem::file_size(recording_path_, error) == 0 || error) {
    result->Error("encoder_failed", "FFmpeg could not save the recording.");
    return;
  }
  result->Success(flutter::EncodableValue(Utf8(recording_path_)));
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_HOTKEY && capture_channel_) {
    const char* action = nullptr;
    switch (wparam) {
      case kScreenshotHotkey: action = "shortcutScreenshot"; break;
      case kRecordingHotkey: action = "shortcutRecording"; break;
      case kOpenHotkey: action = "shortcutOpen"; break;
    }
    if (action) {
      capture_channel_->InvokeMethod(action, nullptr);
      return 0;
    }
  }
  if (message == WM_DESTROY) {
    UnregisterHotKey(hwnd, kScreenshotHotkey);
    UnregisterHotKey(hwnd, kRecordingHotkey);
    UnregisterHotKey(hwnd, kOpenHotkey);
  }
  if (message == WM_SYSCOMMAND && (wparam & 0xfff0) == SC_MINIMIZE &&
      IsRectEmpty(&preview_restore_bounds_)) {
    DockPanel(false);
    return 0;
  }
  if (message == WM_DESTROY && tray_icon_added_) {
    auto icon = TrayIcon(hwnd);
    Shell_NotifyIcon(NIM_DELETE, &icon);
    tray_icon_added_ = false;
  }
  if (message == kTrayMessage && wparam == kTrayIcon) {
    if (lparam == NIN_BALLOONUSERCLICK && !notification_path_.empty()) {
      PIDLIST_ABSOLUTE item = nullptr;
      if (SUCCEEDED(SHParseDisplayName(notification_path_.c_str(), nullptr,
                                       &item, 0, nullptr))) {
        SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
        CoTaskMemFree(item);
      }
    } else if (lparam == WM_LBUTTONUP) {
      RestorePanel();
    } else if (lparam == WM_RBUTTONUP) {
      POINT cursor{};
      GetCursorPos(&cursor);
      HMENU menu = CreatePopupMenu();
      if (!menu) return 0;
      AppendMenu(menu, MF_STRING, 1, L"Open FreeRec");
      AppendMenu(menu, MF_STRING, 2, L"Exit");
      SetForegroundWindow(hwnd);
      const UINT command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY,
                                         cursor.x, cursor.y, 0, hwnd, nullptr);
      DestroyMenu(menu);
      PostMessage(hwnd, WM_NULL, 0, 0);
      if (command == 1) RestorePanel();
      if (command == 2) PostMessage(hwnd, WM_CLOSE, 0, 0);
    }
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
