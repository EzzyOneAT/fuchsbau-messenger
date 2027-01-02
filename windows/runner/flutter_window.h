#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <shobjidl.h>

#include <memory>
#include <string>

#include "anruf.h"
#include "film.h"
#include "sperre.h"
#include "ton.h"
#include "video.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Fuchsbau: Hierueber sagt die App, dass es etwas Neues gibt.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> melder_;

  // Fuchsbau: Deutsch oder Englisch, fuer lib/geraetesprache.dart
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> sprache_;

  // Fuchsbau: Bildauswahl fuer lib/bildwahl.dart
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> bilder_;

  // Fuchsbau: Sicherungen und Dokumente fuer lib/dateiwahl.dart
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> datei_;

  // Fuchsbau: Sprachnachrichten
  std::unique_ptr<Ton> ton_;

  // Fuchsbau: Anrufe
  std::unique_ptr<Anruf> anruf_;

  // Fuchsbau: YouTube und TikTok
  std::unique_ptr<Video> video_;

  // Fuchsbau: Videos verschicken und ansehen
  std::unique_ptr<Film> film_;

  // Fuchsbau: App-Sperre
  std::unique_ptr<Sperre> sperre_;

  // Oeffnet das Fenster "Oeffnen" oder (mit |name|) "Speichern unter". Leer,
  // wenn abgebrochen wurde.
  std::string DateiWaehlen(const COMDLG_FILTERSPEC& art,
                           const std::wstring& name = L"",
                           const std::wstring& endung = L"");

  // Laesst den Knopf in der Taskleiste blinken (oder hoert damit auf).
  void Blinken(bool an);
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
