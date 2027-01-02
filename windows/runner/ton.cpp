#include "ton.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cstdlib>

#include "utils.h"

namespace {

constexpr DWORD kRate = 48000;
constexpr size_t kLaengstens = kRate * 2 * 60 * 5;  // 5 Minuten

// 48000 Messwerte pro Sekunde, 16 Bit, ein Kanal.
WAVEFORMATEX Format() {
  WAVEFORMATEX format = {};
  format.wFormatTag = WAVE_FORMAT_PCM;
  format.nChannels = 1;
  format.nSamplesPerSec = kRate;
  format.wBitsPerSample = 16;
  format.nBlockAlign = 2;
  format.nAvgBytesPerSec = kRate * 2;
  return format;
}

}  // namespace

Ton::Ton(flutter::BinaryMessenger* bote) {
  using Wert = flutter::EncodableValue;
  kanal_ = std::make_unique<flutter::MethodChannel<Wert>>(
      bote, "fuchsbau/ton", &flutter::StandardMethodCodec::GetInstance());
  kanal_->SetMethodCallHandler([this](const auto& aufruf, auto antwort) {
    const std::string& was = aufruf.method_name();
    if (was == "aufnehmen") {
      if (Aufnehmen()) {
        antwort->Success();
      } else {
        antwort->Error("mikrofon",
                       Tr("Kein Mikrofon gefunden, oder Windows erlaubt es "
                          "nicht (Einstellungen, Datenschutz, Mikrofon).",
                          "No microphone found, or Windows doesn't allow it "
                          "(Settings, Privacy, Microphone)."));
      }
    } else if (was == "stand") {
      if (!mikrofon_) {
        antwort->Success();
        return;
      }
      MMTIME zeit = {};
      zeit.wType = TIME_BYTES;
      ::waveInGetPosition(mikrofon_, &zeit, sizeof(zeit));
      const size_t laenge =
          zeit.wType == TIME_BYTES
              ? std::min<size_t>(zeit.u.cb, aufnahme_.size()) & ~size_t{1}
              : 0;
      // Lautstaerke der letzten Zehntelsekunde
      int lauteste = 0;
      for (size_t i = laenge - std::min<size_t>(laenge, kRate / 5);
           i + 1 < laenge; i += 2) {
        const auto wert = static_cast<int16_t>(aufnahme_[i] |
                                               aufnahme_[i + 1] << 8);
        lauteste = std::max(lauteste, std::abs(static_cast<int>(wert)));
      }
      antwort->Success(Wert(flutter::EncodableList{
          Wert(static_cast<int32_t>(laenge)), Wert(lauteste)}));
    } else if (was == "stopp") {
      antwort->Success(Wert(AufnahmeBeenden()));
    } else if (was == "verwerfen") {
      AufnahmeBeenden();
      antwort->Success();
    } else if (was == "abspielen") {
      const auto* ton = std::get_if<std::vector<uint8_t>>(aufruf.arguments());
      if (ton && Abspielen(*ton)) {
        antwort->Success();
      } else {
        antwort->Error("lautsprecher", Tr("Kein Lautsprecher gefunden.",
                                          "No speaker found."));
      }
    } else if (was == "stelle") {
      MMTIME zeit = {};
      zeit.wType = TIME_BYTES;
      if (!lautsprecher_ || (wiedergabe_kopf_.dwFlags & WHDR_DONE) ||
          ::waveOutGetPosition(lautsprecher_, &zeit, sizeof(zeit)) !=
              MMSYSERR_NOERROR ||
          zeit.wType != TIME_BYTES) {
        Anhalten();
        antwort->Success();
      } else {
        antwort->Success(Wert(static_cast<int32_t>(zeit.u.cb)));
      }
    } else if (was == "anhalten") {
      Anhalten();
      antwort->Success();
    } else {
      antwort->NotImplemented();
    }
  });
}

Ton::~Ton() {
  AufnahmeBeenden();
  Anhalten();
}

bool Ton::Aufnehmen() {
  AufnahmeBeenden();
  const WAVEFORMATEX format = Format();
  if (::waveInOpen(&mikrofon_, WAVE_MAPPER, &format, 0, 0, CALLBACK_NULL) !=
      MMSYSERR_NOERROR) {
    mikrofon_ = nullptr;
    return false;
  }
  // Ein einziger grosser Puffer. Ist er voll, hoert die Aufnahme von selbst
  // auf.
  aufnahme_.assign(kLaengstens, 0);
  aufnahme_kopf_ = {};
  aufnahme_kopf_.lpData = reinterpret_cast<LPSTR>(aufnahme_.data());
  aufnahme_kopf_.dwBufferLength = static_cast<DWORD>(aufnahme_.size());
  if (::waveInPrepareHeader(mikrofon_, &aufnahme_kopf_,
                            sizeof(aufnahme_kopf_)) != MMSYSERR_NOERROR ||
      ::waveInAddBuffer(mikrofon_, &aufnahme_kopf_, sizeof(aufnahme_kopf_)) !=
          MMSYSERR_NOERROR ||
      ::waveInStart(mikrofon_) != MMSYSERR_NOERROR) {
    AufnahmeBeenden();
    return false;
  }
  return true;
}

std::vector<uint8_t> Ton::AufnahmeBeenden() {
  if (!mikrofon_) {
    return {};
  }
  ::waveInReset(mikrofon_);  // Gibt den Puffer sofort zurueck.
  ::waveInUnprepareHeader(mikrofon_, &aufnahme_kopf_, sizeof(aufnahme_kopf_));
  ::waveInClose(mikrofon_);
  mikrofon_ = nullptr;
  aufnahme_.resize(std::min<size_t>(aufnahme_kopf_.dwBytesRecorded,
                                    aufnahme_.size()) &
                   ~size_t{1});
  std::vector<uint8_t> ergebnis;
  ergebnis.swap(aufnahme_);
  return ergebnis;
}

bool Ton::Abspielen(const std::vector<uint8_t>& ton) {
  Anhalten();
  const WAVEFORMATEX format = Format();
  if (::waveOutOpen(&lautsprecher_, WAVE_MAPPER, &format, 0, 0,
                    CALLBACK_NULL) != MMSYSERR_NOERROR) {
    lautsprecher_ = nullptr;
    return false;
  }
  wiedergabe_ = ton;
  wiedergabe_kopf_ = {};
  wiedergabe_kopf_.lpData = reinterpret_cast<LPSTR>(wiedergabe_.data());
  wiedergabe_kopf_.dwBufferLength = static_cast<DWORD>(wiedergabe_.size());
  if (::waveOutPrepareHeader(lautsprecher_, &wiedergabe_kopf_,
                             sizeof(wiedergabe_kopf_)) != MMSYSERR_NOERROR ||
      ::waveOutWrite(lautsprecher_, &wiedergabe_kopf_,
                     sizeof(wiedergabe_kopf_)) != MMSYSERR_NOERROR) {
    Anhalten();
    return false;
  }
  return true;
}

void Ton::Anhalten() {
  if (!lautsprecher_) {
    return;
  }
  ::waveOutReset(lautsprecher_);
  ::waveOutUnprepareHeader(lautsprecher_, &wiedergabe_kopf_,
                           sizeof(wiedergabe_kopf_));
  ::waveOutClose(lautsprecher_);
  lautsprecher_ = nullptr;
  wiedergabe_.clear();
  wiedergabe_.shrink_to_fit();
}
