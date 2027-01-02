#include "anruf.h"

#include <flutter/standard_method_codec.h>
#include <mmdeviceapi.h>
#include <mmsystem.h>
#include <wrl/client.h>
#include <wrl/wrappers/corewrappers.h>

#include <algorithm>
#include <future>
#include <string>
#include <utility>

#include "utils.h"

using Microsoft::WRL::ComPtr;

namespace {

constexpr DWORD kRate = 16000;
constexpr size_t kRahmen = 640;           // Messwerte: 40 Millisekunden
constexpr size_t kVorrat = 3 * kRahmen;   // Damit es nicht ruckelt.
constexpr size_t kHoechstens = 10 * kRahmen;

// Oeffnet das Mikrofon oder den Lautsprecher, die Windows fuer Gespraeche
// vorsieht. Als "Kommunikation" rechnen viele Treiber das Echo heraus.
ComPtr<IAudioClient2> Oeffnen(IMMDeviceEnumerator* geraete, EDataFlow richtung,
                              HANDLE ereignis) {
  ComPtr<IMMDevice> geraet;
  ComPtr<IAudioClient2> ton;
  if (FAILED(geraete->GetDefaultAudioEndpoint(richtung, eCommunications,
                                              &geraet)) ||
      FAILED(geraet->Activate(__uuidof(IAudioClient2), CLSCTX_ALL, nullptr,
                              &ton))) {
    return nullptr;
  }
  AudioClientProperties art = {};
  art.cbSize = sizeof(art);
  art.eCategory = AudioCategory_Communications;
  ton->SetClientProperties(&art);  // Ohne geht es auch.

  WAVEFORMATEX format = {};
  format.wFormatTag = WAVE_FORMAT_PCM;
  format.nChannels = 1;
  format.nSamplesPerSec = kRate;
  format.wBitsPerSample = 16;
  format.nBlockAlign = 2;
  format.nAvgBytesPerSec = kRate * 2;
  constexpr REFERENCE_TIME kPuffer = 100 * 10000;  // 100 Millisekunden
  if (FAILED(ton->Initialize(AUDCLNT_SHAREMODE_SHARED,
                             AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                                 AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                                 AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                             kPuffer, 0, &format, nullptr)) ||
      FAILED(ton->SetEventHandle(ereignis))) {
    return nullptr;
  }
  return ton;
}

}  // namespace

Anruf::Anruf(flutter::BinaryMessenger* bote, HWND haupt) : haupt_(haupt) {
  using Wert = flutter::EncodableValue;
  using Bytes = std::vector<uint8_t>;
  kanal_ = std::make_unique<flutter::MethodChannel<Wert>>(
      bote, "fuchsbau/anruf", &flutter::StandardMethodCodec::GetInstance());
  kanal_->SetMethodCallHandler([this](const auto& aufruf, auto antwort) {
    const std::string& was = aufruf.method_name();
    const auto* bytes = std::get_if<Bytes>(aufruf.arguments());
    if (was == "klingeln") {
      const auto& wie = std::get<flutter::EncodableMap>(*aufruf.arguments());
      const auto* ton = std::get_if<Bytes>(&wie.at(Wert("ton")));
      Wiederholen(ton ? *ton : Bytes());
      Blinken(std::get<bool>(wie.at(Wert("melden"))));
    } else if (was == "freizeichen" && bytes) {
      Wiederholen(*bytes);
    } else if (was == "ruhe") {
      Wiederholen({});
      Blinken(false);
    } else if (was == "starten") {
      if (!Starten()) {
        antwort->Error("ton",
                       Tr("Kein Mikrofon oder Lautsprecher gefunden, oder "
                          "Windows erlaubt es nicht (Einstellungen, "
                          "Datenschutz, Mikrofon).",
                          "No microphone or speaker found, or Windows doesn't "
                          "allow it (Settings, Privacy, Microphone)."));
        return;
      }
    } else if (was == "spielen" && bytes) {
      Spielen(*bytes);
    } else if (was == "stopp") {
      Stopp();
    } else if (was != "erlauben") {  // Windows fragt nicht vorher.
      antwort->NotImplemented();
      return;
    }
    antwort->Success();
  });
}

Anruf::~Anruf() { Stopp(); }

void Anruf::Wiederholen(std::vector<uint8_t> wav) {
  // Erst still, dann austauschen: Windows liest direkt aus schleife_.
  ::PlaySoundW(nullptr, nullptr, 0);
  schleife_ = std::move(wav);
  if (schleife_.empty()) return;
  ::PlaySoundW(reinterpret_cast<LPCWSTR>(schleife_.data()), nullptr,
               SND_MEMORY | SND_LOOP | SND_ASYNC | SND_NODEFAULT);
}

void Anruf::Blinken(bool an) {
  FLASHWINFO info = {};
  info.cbSize = sizeof(info);
  info.hwnd = haupt_;
  info.dwFlags = an ? (FLASHW_ALL | FLASHW_TIMER) : FLASHW_STOP;
  ::FlashWindowEx(&info);
}

bool Anruf::Starten() {
  Stopp();
  laeuft_ = true;
  std::promise<bool> geht;
  auto antwort = geht.get_future();
  faden_ = std::thread([this, geht = std::move(geht)]() mutable {
    const HRESULT start = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    const bool da = Sprechen([&geht] { geht.set_value(true); });
    if (!da) geht.set_value(false);
    // Kopfhoerer ein- oder ausgesteckt? Dann mit dem neuen Geraet weiter.
    while (da && laeuft_) {
      ::Sleep(200);
      Sprechen([] {});
    }
    if (SUCCEEDED(start)) ::CoUninitialize();
  });
  if (antwort.get()) return true;
  Stopp();
  return false;
}

bool Anruf::Sprechen(const std::function<void()>& bereit) {
  const Microsoft::WRL::Wrappers::Event ereignisse[] = {
      Microsoft::WRL::Wrappers::Event(
          ::CreateEventW(nullptr, FALSE, FALSE, nullptr)),
      Microsoft::WRL::Wrappers::Event(
          ::CreateEventW(nullptr, FALSE, FALSE, nullptr))};
  const HANDLE warten[] = {ereignisse[0].Get(), ereignisse[1].Get()};
  ComPtr<IMMDeviceEnumerator> geraete;
  if (FAILED(::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&geraete)))) {
    return false;
  }
  const auto mikrofon = Oeffnen(geraete.Get(), eCapture, warten[0]);
  const auto lautsprecher = Oeffnen(geraete.Get(), eRender, warten[1]);
  ComPtr<IAudioCaptureClient> ein;
  ComPtr<IAudioRenderClient> aus;
  UINT32 platz = 0;
  if (!mikrofon || !lautsprecher ||
      FAILED(mikrofon->GetService(IID_PPV_ARGS(&ein))) ||
      FAILED(lautsprecher->GetService(IID_PPV_ARGS(&aus))) ||
      FAILED(lautsprecher->GetBufferSize(&platz)) ||
      FAILED(mikrofon->Start()) || FAILED(lautsprecher->Start())) {
    return false;
  }
  bereit();

  std::vector<uint8_t> sammler;
  while (laeuft_) {
    ::WaitForMultipleObjects(2, warten, FALSE, 200);
    if (!Aufnehmen(ein.Get(), sammler) ||
        !Abspielen(lautsprecher.Get(), aus.Get(), platz)) {
      break;
    }
  }
  mikrofon->Stop();
  lautsprecher->Stop();
  return true;
}

bool Anruf::Aufnehmen(IAudioCaptureClient* ein, std::vector<uint8_t>& sammler) {
  UINT32 anzahl = 0;
  while (SUCCEEDED(ein->GetNextPacketSize(&anzahl))) {
    if (anzahl == 0) return true;
    BYTE* daten = nullptr;
    DWORD art = 0;
    if (FAILED(ein->GetBuffer(&daten, &anzahl, &art, nullptr, nullptr))) break;
    if (art & AUDCLNT_BUFFERFLAGS_SILENT) {
      sammler.resize(sammler.size() + anzahl * 2);
    } else {
      sammler.insert(sammler.end(), daten, daten + anzahl * 2);
    }
    ein->ReleaseBuffer(anzahl);
    while (sammler.size() >= kRahmen * 2) {
      const auto ende = sammler.begin() + kRahmen * 2;
      {
        const std::lock_guard<std::mutex> zu(schloss_);
        aufgenommen_.emplace_back(sammler.begin(), ende);
      }
      sammler.erase(sammler.begin(), ende);
      ::PostMessage(haupt_, kAufgenommen, 0, 0);
    }
  }
  return false;
}

bool Anruf::Abspielen(IAudioClient2* lautsprecher, IAudioRenderClient* aus,
                      UINT32 platz) {
  UINT32 belegt = 0;
  BYTE* daten = nullptr;
  if (FAILED(lautsprecher->GetCurrentPadding(&belegt))) return false;
  const UINT32 frei = platz - belegt;
  if (frei == 0) return true;
  if (FAILED(aus->GetBuffer(frei, &daten))) return false;
  {
    const std::lock_guard<std::mutex> zu(schloss_);
    if (wartend_.size() >= kVorrat) sammeln_ = false;
    const size_t anzahl =
        sammeln_ ? 0 : std::min<size_t>(frei, wartend_.size());
    auto* werte = reinterpret_cast<int16_t*>(daten);
    std::copy_n(wartend_.begin(), anzahl, werte);
    std::fill(werte + anzahl, werte + frei, int16_t{0});
    wartend_.erase(wartend_.begin(), wartend_.begin() + anzahl);
    if (wartend_.empty()) sammeln_ = true;
  }
  return SUCCEEDED(aus->ReleaseBuffer(frei, 0));
}

void Anruf::Spielen(const std::vector<uint8_t>& rahmen) {
  const auto* werte = reinterpret_cast<const int16_t*>(rahmen.data());
  const std::lock_guard<std::mutex> zu(schloss_);
  wartend_.insert(wartend_.end(), werte, werte + rahmen.size() / 2);
  // Nach einer Stockung kommt alles auf einmal. Dann das Alte weglassen, sonst
  // spraeche man ab jetzt immer mit Verspaetung.
  if (wartend_.size() > kHoechstens) {
    wartend_.erase(wartend_.begin(), wartend_.end() - kVorrat);
  }
}

void Anruf::Weitergeben() {
  std::vector<std::vector<uint8_t>> neu;
  {
    const std::lock_guard<std::mutex> zu(schloss_);
    neu.swap(aufgenommen_);
  }
  for (auto& rahmen : neu) {
    kanal_->InvokeMethod(
        "ton", std::make_unique<flutter::EncodableValue>(std::move(rahmen)));
  }
}

void Anruf::Stopp() {
  Wiederholen({});
  Blinken(false);
  laeuft_ = false;
  if (faden_.joinable()) faden_.join();
  aufgenommen_.clear();
  wartend_.clear();
  sammeln_ = true;
}
