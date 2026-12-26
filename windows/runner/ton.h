#ifndef RUNNER_TON_H_
#define RUNNER_TON_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <mmsystem.h>

#include <cstdint>
#include <memory>
#include <vector>

// Mikrofon und Lautsprecher fuer lib/tongeraet.dart. Der Ton bleibt im
// Arbeitsspeicher und wird nie in eine Datei geschrieben.
class Ton {
 public:
  explicit Ton(flutter::BinaryMessenger* bote);
  ~Ton();

  Ton(const Ton&) = delete;
  Ton& operator=(const Ton&) = delete;

 private:
  bool Aufnehmen();
  std::vector<uint8_t> AufnahmeBeenden();
  bool Abspielen(const std::vector<uint8_t>& ton);
  void Anhalten();

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> kanal_;

  HWAVEIN mikrofon_ = nullptr;
  WAVEHDR aufnahme_kopf_ = {};
  std::vector<uint8_t> aufnahme_;

  HWAVEOUT lautsprecher_ = nullptr;
  WAVEHDR wiedergabe_kopf_ = {};
  std::vector<uint8_t> wiedergabe_;
};

#endif  // RUNNER_TON_H_
