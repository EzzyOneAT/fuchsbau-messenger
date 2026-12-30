#ifndef RUNNER_ANRUF_H_
#define RUNNER_ANRUF_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <audioclient.h>

#include <atomic>
#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

// Klingeln und Sprechen fuer lib/anrufgeraet.dart.
class Anruf {
 public:
  // Diese Nachricht bekommt das Hauptfenster, wenn vom Mikrofon etwas da ist.
  static constexpr UINT kAufgenommen = WM_APP + 2;

  Anruf(flutter::BinaryMessenger* bote, HWND haupt);
  ~Anruf();

  Anruf(const Anruf&) = delete;
  Anruf& operator=(const Anruf&) = delete;

  // Fuer das Hauptfenster: Schickt der App, was aufgenommen wurde.
  void Weitergeben();

 private:
  // Ein Ton in Endlosschleife. Leer: still.
  void Wiederholen(std::vector<uint8_t> wav);
  void Blinken(bool an);
  bool Starten();
  void Spielen(const std::vector<uint8_t>& rahmen);
  void Stopp();

  // Laeuft nebenher, solange gesprochen wird. Ruft |bereit| auf, sobald beide
  // Geraete an sind, und kehrt zurueck, wenn eines ausfaellt. false: Es ging
  // gar nicht.
  bool Sprechen(const std::function<void()>& bereit);
  bool Aufnehmen(IAudioCaptureClient* ein, std::vector<uint8_t>& sammler);
  bool Abspielen(IAudioClient2* lautsprecher, IAudioRenderClient* aus,
                 UINT32 platz);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> kanal_;
  HWND haupt_;
  std::vector<uint8_t> schleife_;

  std::thread faden_;
  std::atomic<bool> laeuft_ = false;
  std::mutex schloss_;  // fuer alles darunter
  std::vector<std::vector<uint8_t>> aufgenommen_;
  std::deque<int16_t> wartend_;
  bool sammeln_ = true;
};

#endif  // RUNNER_ANRUF_H_
