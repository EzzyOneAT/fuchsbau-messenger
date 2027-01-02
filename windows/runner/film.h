#ifndef RUNNER_FILM_H_
#define RUNNER_FILM_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "video.h"

// Der Windows-Teil von lib/filmgeraet.dart: ein Video auswaehlen, Standbilder
// zeigen, es verkleinern und abspielen.
//
// Das verkleinerte Video liegt nur im Arbeitsspeicher. Abgespielt wird im
// Fenster von video.cpp: Was ein anderer geschickt hat, packt dort ein eigener,
// abgeschotteter Prozess aus und nicht diese App.
class Film {
 public:
  // Ein anderer Thread ist fertig. |l| ist die Aufgabe fuer den Haupt-Thread.
  static constexpr UINT kAufgabe = WM_APP + 30;

  Film(flutter::BinaryMessenger* bote, HWND haupt, Video* video,
       std::function<std::string()> waehlen);
  ~Film();

  Film(const Film&) = delete;
  Film& operator=(const Film&) = delete;

  // Auch ohne |film| aufrufen: Dann wird die Aufgabe nur weggeraeumt.
  static void Erledigen(const Film* film, LPARAM l);

 private:
  using Wert = flutter::EncodableValue;
  using Antwort = std::shared_ptr<flutter::MethodResult<Wert>>;
  using Bytes = std::vector<uint8_t>;

  void Abspielen(int64_t laenge, Antwort antwort);
  void Standbild(int64_t ms, Antwort antwort);
  void Verkleinern(const flutter::EncodableMap& was, Antwort antwort);

  std::shared_ptr<flutter::MethodChannel<Wert>> kanal_;
  HWND haupt_;
  Video* video_;
  std::wstring pfad_;
  Bytes klein_;
  std::shared_ptr<std::atomic<bool>> abbruch_;
};

#endif  // RUNNER_FILM_H_
