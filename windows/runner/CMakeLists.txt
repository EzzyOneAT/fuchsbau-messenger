cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "anruf.cpp"
  "ersetzen.cpp"
  "film.cpp"
  "flutter_window.cpp"
  "main.cpp"
  "sperre.cpp"
  "ton.cpp"
  "utils.cpp"
  "video.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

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
# Fuchsbau: Mikrofon und Lautsprecher (ton.cpp, anruf.cpp)
target_link_libraries(${BINARY_NAME} PRIVATE "winmm.lib")
# Fuchsbau: Windows Hello (sperre.cpp)
target_link_libraries(${BINARY_NAME} PRIVATE "runtimeobject.lib")
# Fuchsbau: Videos verkleinern (film.cpp)
target_link_libraries(${BINARY_NAME} PRIVATE "windowsapp.lib")
set_source_files_properties("film.cpp" PROPERTIES COMPILE_OPTIONS "/std:c++20")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Fuchsbau: WebView2 von Microsoft (video.cpp). Wird einmal geladen. Die
# Pruefsumme stellt sicher, dass es immer genau dieses Paket ist.
set(WEBVIEW2 "${CMAKE_BINARY_DIR}/webview2")
if(NOT EXISTS "${WEBVIEW2}/build/native/include/WebView2.h")
  file(DOWNLOAD
    "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/1.0.2849.39/microsoft.web.webview2.1.0.2849.39.nupkg"
    "${WEBVIEW2}.zip" TLS_VERIFY ON
    EXPECTED_HASH SHA256=099ec21f62e0e29ef9d9a991d096421efb256bdfdb64984216395736043560fd)
  file(ARCHIVE_EXTRACT INPUT "${WEBVIEW2}.zip" DESTINATION "${WEBVIEW2}")
endif()
target_include_directories(${BINARY_NAME} SYSTEM PRIVATE
  "${WEBVIEW2}/build/native/include")
target_link_libraries(${BINARY_NAME} PRIVATE
  "${WEBVIEW2}/build/native/x64/WebView2LoaderStatic.lib" "shlwapi.lib")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
