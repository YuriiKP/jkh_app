cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Исходники в UTF-8: в меню трея русские строки, без флага MSVC читает их как ANSI.
target_compile_options(${BINARY_NAME} PRIVATE "/utf-8")

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Запуск приложения от имени администратора (нужно для TUN/Wintun).
target_link_options(${BINARY_NAME} PRIVATE "/MANIFESTUAC:level='requireAdministrator'")

# Копируем Xray-core рядом с приложением (vendor/windows скачивается scripts/fetch-core.ps1).
# copy_if_different не перезаписывает неизменённые файлы — это позволяет собирать
# приложение, даже если xray.exe уже запущен и файл заблокирован.
set(JKH_XRAY_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../vendor/windows")
if(EXISTS "${JKH_XRAY_DIR}/xray.exe")
  add_custom_command(TARGET ${BINARY_NAME} POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_FILE_DIR:${BINARY_NAME}>/xray"
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
      "${JKH_XRAY_DIR}/xray.exe"
      "${JKH_XRAY_DIR}/wintun.dll"
      "${JKH_XRAY_DIR}/geoip.dat"
      "${JKH_XRAY_DIR}/geosite.dat"
      "${JKH_XRAY_DIR}/LICENSE"
      "${JKH_XRAY_DIR}/LICENSE-Wintun"
      "$<TARGET_FILE_DIR:${BINARY_NAME}>/xray"
    COMMENT "Bundling Xray-core for Windows")
endif()
