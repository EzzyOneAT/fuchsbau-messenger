#ifndef RUNNER_SPERRE_H_
#define RUNNER_SPERRE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// App-Sperre fuer lib/sperre.dart. "Windows Hello" prueft selbst Gesicht,
// Finger oder PIN und sagt uns nur, ob es gepasst hat.
class Sperre {
 public:
  // Diese Nachricht bekommt das Hauptfenster, wenn der Nutzer geantwortet hat.
  static constexpr UINT kFertig = WM_APP + 1;

  Sperre(flutter::BinaryMessenger* bote, HWND haupt);

  // Fuer das Hauptfenster: |w| und |l| aus der Nachricht.
  void Beantworten(WPARAM w, LPARAM l);

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> kanal_;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> frage_;
  LPARAM nummer_ = 0;  // Antworten auf aeltere Fragen zaehlen nicht mehr.
};

#endif  // RUNNER_SPERRE_H_
