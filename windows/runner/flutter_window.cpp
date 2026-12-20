#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr const wchar_t kSettingsKey[] = L"Software\\Cooper81\\DennsDownloader";
constexpr const wchar_t kPlacementValue[] = L"WindowPlacement";

// Setzt das Fenster dorthin zurück, wo es zuletzt war. Windows schiebt es von
// selbst auf einen sichtbaren Bildschirm, wenn der frühere fehlt.
void RestorePlacement(HWND hwnd) {
  WINDOWPLACEMENT placement = {};
  DWORD size = sizeof(placement);
  if (::RegGetValueW(HKEY_CURRENT_USER, kSettingsKey, kPlacementValue,
                     RRF_RT_REG_BINARY, nullptr, &placement,
                     &size) != ERROR_SUCCESS ||
      size != sizeof(placement) || placement.length != sizeof(placement)) {
    return;
  }
  const bool maximized = placement.showCmd == SW_SHOWMAXIMIZED;
  // Noch unsichtbar setzen, gezeigt wird erst mit dem ersten Bild.
  placement.showCmd = SW_HIDE;
  ::SetWindowPlacement(hwnd, &placement);
  // Auf einem Bildschirm mit anderer Skalierung passt Windows die Größe beim
  // Wechsel an, der zweite Aufruf stellt die gemerkte wieder her.
  ::SetWindowPlacement(hwnd, &placement);
  if (maximized) {
    ::SetPropW(hwnd, L"DennsMaximized", reinterpret_cast<HANDLE>(1));
  }
}

}  // namespace

void FlutterWindow::SavePlacement(HWND hwnd) {
  // Minimiert zählt die Lage davor.
  if (!::IsWindowVisible(hwnd) || ::IsIconic(hwnd) ||
      !(::GetWindowLongPtr(hwnd, GWL_STYLE) & WS_THICKFRAME)) {
    return;
  }
  WINDOWPLACEMENT placement = {};
  placement.length = sizeof(placement);
  if (!::GetWindowPlacement(hwnd, &placement)) {
    return;
  }
  ::RegSetKeyValueW(HKEY_CURRENT_USER, kSettingsKey, kPlacementValue,
                    REG_BINARY, &placement, sizeof(placement));
}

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

  RestorePlacement(GetHandle());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (::RemovePropW(GetHandle(), L"DennsMaximized")) {
      ::ShowWindow(GetHandle(), SW_SHOWMAXIMIZED);
    } else {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Nach dem Verschieben, Vergrößern, Maximieren und vor dem Schließen merken.
  // Die App beendet sich auch ohne WM_CLOSE, deshalb nicht erst dann.
  if (message == WM_EXITSIZEMOVE || message == WM_CLOSE ||
      message == WM_MOVE || message == WM_SIZE) {
    SavePlacement(hwnd);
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
