#ifndef RUNNER_VIDEO_H_
#define RUNNER_VIDEO_H_

#include <WebView2.h>
#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <wrl/client.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

// Spielt ein Video in einem eigenen Fenster ab: eines von YouTube oder TikTok fuer
// lib/video.dart, oder ein verschicktes fuer film.cpp. Die Webseite laeuft in WebView2 von Microsoft, also in eigenen Prozessen, und
// kommt damit nicht an den Speicher der App.
class Video {
 public:
  Video(flutter::BinaryMessenger* bote, HWND haupt);
  ~Video();

  Video(const Video&) = delete;
  Video& operator=(const Video&) = delete;

  // Ein verschicktes Video. Es kommt nicht aus dem Internet, sondern Stueck
  // fuer Stueck aus der App.
  struct Eigenes {
    int64_t laenge = 0;
    std::function<void(int64_t ab, int64_t anzahl,
                       std::function<void(const std::vector<uint8_t>*)>)>
        lesen;
    // Der PC kann es abspielen. Darf man es jetzt sehen?
    std::function<void(std::function<void(bool)>)> bereit;
    std::function<void(const std::string& fehler)> zu;
    std::string geht_nicht;
  };

  void Oeffnen(const std::string& seite, Eigenes eigenes);
  void Schliessen() { Schliessen(""); }

 private:
  using Antwort =
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>;

  // |danach| erfaehrt, ob es geklappt hat.
  void Starten(const std::string& seite, std::function<void(bool)> danach);
  HRESULT Einrichten(const std::string& seite);
  HRESULT EigenesEinrichten(ICoreWebView2* web);
  void Liefern(ICoreWebView2WebResourceRequestedEventArgs* anfrage);
  void Vollbild(bool an);
  void Schliessen(const std::string& fehler);
  static LRESULT CALLBACK Nachricht(HWND fenster, UINT was, WPARAM w, LPARAM l);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> kanal_;
  HWND haupt_;
  HWND fenster_ = nullptr;
  std::optional<Eigenes> eigenes_;
  WINDOWPLACEMENT platz_ = {sizeof(WINDOWPLACEMENT)};
  Microsoft::WRL::ComPtr<ICoreWebView2Environment> umgebung_;
  Microsoft::WRL::ComPtr<ICoreWebView2Controller> steuerung_;
};

#endif  // RUNNER_VIDEO_H_
