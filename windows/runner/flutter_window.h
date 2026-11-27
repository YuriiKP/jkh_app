#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shellapi.h>
#include <windows.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // Сообщение от второго экземпляра: показать окно из трея.
  static constexpr UINT kShowWindowMessage = WM_APP + 2;

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Крестик закрытия прячет окно в трей; выход — через меню трея.
  void HideToTray();
  void RestoreFromTray();
  void AddTrayIcon();
  void RemoveTrayIcon();
  void ShowTrayMenu();

  static constexpr UINT kTrayMessage = WM_APP + 1;
  static constexpr UINT kTrayIconId = 1;
  static constexpr UINT kMenuOpen = 1;
  static constexpr UINT kMenuQuit = 2;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  NOTIFYICONDATAW tray_icon_ = {};
  bool tray_icon_added_ = false;
  bool quitting_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
