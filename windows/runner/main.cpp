#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"
#include "win32_window.h"

namespace {

// Заголовок окна: вместе с классом окна по нему второй экземпляр находит
// уже запущенное приложение.
constexpr wchar_t kWindowTitle[] = L"Jkh";

// Имя мьютекса одного экземпляра (Local — свой на каждую сессию пользователя).
constexpr wchar_t kSingleInstanceMutex[] = L"Local\\JkhSingleInstance";

// ID, с которым плагин app_links принимает ссылку через WM_COPYDATA.
constexpr ULONG_PTR kAppLinkMessageId = WM_USER + 2;

// Аргумент похож на URI (`jkh://import?url=...`): есть схема до разделителя.
bool LooksLikeLink(const std::string& argument) {
  for (const char symbol : argument) {
    if (symbol == ':') return true;
    const bool allowed =
        (symbol >= 'a' && symbol <= 'z') || (symbol >= 'A' && symbol <= 'Z') ||
        (symbol >= '0' && symbol <= '9') || symbol == '+' || symbol == '.' ||
        symbol == '-';
    if (!allowed) return false;
  }
  return false;
}

std::string ToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, nullptr,
                                         0, nullptr, nullptr);
  if (size <= 1) return std::string();
  std::string utf8(size - 1, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, &utf8[0], size, nullptr,
                        nullptr);
  return utf8;
}

std::wstring ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int size = ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, nullptr, 0);
  if (size <= 1) return std::wstring();
  std::wstring wide(size - 1, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, &wide[0], size);
  return wide;
}

// Передаёт ссылку запущенному окну: app_links получает её как WM_COPYDATA.
void SendLink(HWND window, const std::wstring& link) {
  const std::string utf8 = ToUtf8(link);
  if (utf8.empty()) return;
  COPYDATASTRUCT data = {};
  data.dwData = kAppLinkMessageId;
  data.cbData = static_cast<DWORD>(utf8.size());
  data.lpData = const_cast<char*>(utf8.c_str());
  ::SendMessageW(window, WM_COPYDATA, reinterpret_cast<WPARAM>(window),
                 reinterpret_cast<LPARAM>(&data));
}

// Второй экземпляр: показать окно запущенного приложения, отдать ему ссылку
// (если приложение открыли через jkh://) и выйти.
void HandOverToRunningInstance(const std::vector<std::string>& arguments) {
  const wchar_t* window_class = Win32Window::GetWindowClassName();
  HWND running = nullptr;
  // Первый экземпляр мог ещё не создать окно — ждём до двух секунд.
  for (int attempt = 0; attempt < 40 && running == nullptr; ++attempt) {
    running = ::FindWindowW(window_class, kWindowTitle);
    if (running == nullptr) ::Sleep(50);
  }
  if (running == nullptr) return;
  if (!arguments.empty() && LooksLikeLink(arguments.front())) {
    SendLink(running, ToWide(arguments.front()));
  }
  ::PostMessageW(running, FlutterWindow::kShowWindowMessage, 0, 0);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // Один экземпляр на сессию: второе копирование показывает уже запущенное окно.
  HANDLE single_instance = ::CreateMutexW(nullptr, FALSE, kSingleInstanceMutex);
  if (single_instance != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    ::CloseHandle(single_instance);
    HandOverToRunningInstance(GetCommandLineArguments());
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(560, 800);
  if (!window.Create(kWindowTitle, origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
