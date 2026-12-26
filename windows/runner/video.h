#ifndef RUNNER_VIDEO_H_
#define RUNNER_VIDEO_H_

#include <WebView2.h>
#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <wrl/client.h>

#include <memory>
#include <string>

// Spielt ein Video von YouTube oder TikTok fuer lib/video.dart in einem eigenen Fenster ab.
// Die Webseite laeuft in WebView2 von Microsoft, also in eigenen Prozessen, und
// kommt damit nicht an den Speicher der App.
class Video {
 public:
  Video(flutter::BinaryMessenger* bote, HWND haupt);
  ~Video();

  Video(const Video&) = delete;
  Video& operator=(const Video&) = delete;

 private:
  using Antwort =
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>;

  void Oeffnen(const std::string& seite, Antwort antwort);
  HRESULT Einrichten(const std::string& seite);
  void Vollbild(bool an);
  void Schliessen();
  static LRESULT CALLBACK Nachricht(HWND fenster, UINT was, WPARAM w, LPARAM l);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> kanal_;
  HWND haupt_;
  HWND fenster_ = nullptr;
  WINDOWPLACEMENT platz_ = {sizeof(WINDOWPLACEMENT)};
  Microsoft::WRL::ComPtr<ICoreWebView2Environment> umgebung_;
  Microsoft::WRL::ComPtr<ICoreWebView2Controller> steuerung_;
};

#endif  // RUNNER_VIDEO_H_
