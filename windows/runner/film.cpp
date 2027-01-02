#include "film.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Editing.h>
#include <winrt/Windows.Media.MediaProperties.h>
#include <winrt/Windows.Media.Transcoding.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>

#include <chrono>
#include <thread>
#include <utility>

#include "utils.h"

namespace medien = winrt::Windows::Media;
namespace ablage = winrt::Windows::Storage;
using winrt::Windows::Foundation::TimeSpan;

namespace {

// Ein eigenes, winziges Programm fuer den Player. Es darf nichts laden ausser
// dem Video, und das liefert die App selbst.
constexpr char kSeite[] = R"(<!doctype html>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; media-src 'self'">
<style>html, body { height: 100%; margin: 0; background: #000; overflow: hidden } video { display: block; width: 100%; height: 100%; visibility: hidden }</style>
<video controls controlslist="nodownload noremoteplayback" disablepictureinpicture disableremoteplayback preload="auto"></video>
<script>
const v = document.querySelector('video'), sagen = (x) => chrome.webview.postMessage(x);
v.oncanplay = () => { v.oncanplay = null; sagen(v.videoWidth ? 'bereit' : 'kaputt') };
v.onerror = () => sagen('kaputt');
chrome.webview.addEventListener('message', () => { v.style.visibility = 'visible'; v.play() });
v.src = 'film';
</script>
)";

const char* GehtNicht() {
  return Tr(
      "Dieser PC kann das Video nicht abspielen. Meistens fehlt ihm H.265: Dann "
      "sieh es am Handy an oder lass es dir verkleinert schicken.",
      "This PC can't play the video. Usually it is missing H.265: In that case "
      "watch it on your phone or ask for a smaller version.");
}

using Aufgabe = std::function<void()>;

void ImHauptThread(HWND haupt, Aufgabe aufgabe) {
  auto* paket = new Aufgabe(std::move(aufgabe));
  if (!::PostMessage(haupt, Film::kAufgabe, 0,
                     reinterpret_cast<LPARAM>(paket))) {
    delete paket;
  }
}

std::vector<uint8_t> AllesLesen(
    const ablage::Streams::IRandomAccessStream& strom) {
  const uint32_t laenge = static_cast<uint32_t>(strom.Size());
  ablage::Streams::DataReader leser(strom.GetInputStreamAt(0));
  std::vector<uint8_t> bytes(leser.LoadAsync(laenge).get());
  leser.ReadBytes(bytes);
  return bytes;
}

std::vector<uint8_t> StandbildHolen(const std::wstring& pfad, int64_t ms) {
  const auto datei = ablage::StorageFile::GetFileFromPathAsync(pfad).get();
  medien::Editing::MediaComposition film;
  film.Clips().Append(
      medien::Editing::MediaClip::CreateFromFileAsync(datei).get());
  return AllesLesen(
      film.GetThumbnailAsync(
              std::chrono::milliseconds(ms), 0, 540,
              medien::Editing::VideoFramePrecision::NearestFrame)
          .get());
}

struct Plan {
  uint32_t breite, hoehe, bitrate;
  std::chrono::microseconds von, bis;
};

// Leer, wenn abgebrochen wurde.
std::vector<uint8_t> Umwandeln(const std::wstring& pfad, const Plan& plan,
                               const std::atomic<bool>& abbruch,
                               const std::function<void(double)>& fortschritt) {
  const auto datei = ablage::StorageFile::GetFileFromPathAsync(pfad).get();
  const auto alt =
      medien::MediaProperties::MediaEncodingProfile::CreateFromFileAsync(datei)
          .get();
  auto neu = medien::MediaProperties::MediaEncodingProfile::CreateMp4(
      medien::MediaProperties::VideoEncodingQuality::HD1080p);
  neu.Audio(nullptr);  // Den Ton uebernimmt lib/mp4.dart unveraendert.
  auto bild = neu.Video();
  bild.Width(plan.breite);
  bild.Height(plan.hoehe);
  bild.Bitrate(plan.bitrate);
  const auto takt = alt.Video().FrameRate();
  const double bilder =
      takt.Denominator() ? 1.0 * takt.Numerator() / takt.Denominator() : 0;
  if (bilder >= 1 && bilder <= 61) {
    bild.FrameRate().Numerator(takt.Numerator());
    bild.FrameRate().Denominator(takt.Denominator());
  } else {
    bild.FrameRate().Numerator(bilder > 61 ? 60 : 30);
    bild.FrameRate().Denominator(1);
  }

  medien::Transcoding::MediaTranscoder werkzeug;
  werkzeug.AlwaysReencode(true);
  werkzeug.TrimStartTime(std::chrono::duration_cast<TimeSpan>(plan.von));
  werkzeug.TrimStopTime(std::chrono::duration_cast<TimeSpan>(plan.bis));
  ablage::Streams::InMemoryRandomAccessStream ziel;
  const auto bereit = werkzeug
                          .PrepareStreamTranscodeAsync(
                              datei.OpenReadAsync().get(), ziel, neu)
                          .get();
  if (!bereit.CanTranscode()) throw winrt::hresult_error(E_FAIL);

  auto stand = std::make_shared<std::atomic<double>>(0);
  const auto arbeit = bereit.TranscodeAsync();
  arbeit.Progress([stand](const auto&, double wert) { *stand = wert / 100; });
  while (arbeit.Status() ==
         winrt::Windows::Foundation::AsyncStatus::Started) {
    if (abbruch) arbeit.Cancel();
    ::Sleep(100);
    fortschritt(*stand);
  }
  if (abbruch) return {};
  arbeit.GetResults();  // wirft, wenn etwas nicht geklappt hat
  return AllesLesen(ziel);
}

int64_t Zahl(const flutter::EncodableMap& karte, const char* name) {
  return karte.at(flutter::EncodableValue(name)).LongValue();
}

}  // namespace

Film::Film(flutter::BinaryMessenger* bote, HWND haupt, Video* video,
           std::function<std::string()> waehlen)
    : haupt_(haupt), video_(video) {
  kanal_ = std::make_shared<flutter::MethodChannel<Wert>>(
      bote, "fuchsbau/film", &flutter::StandardMethodCodec::GetInstance());
  kanal_->SetMethodCallHandler([this, waehlen](const auto& aufruf,
                                               auto einmalig) {
    const Antwort antwort = std::move(einmalig);
    const std::string& was = aufruf.method_name();
    const Wert* mit = aufruf.arguments();
    if (was == "waehlen") {
      const std::string pfad = waehlen();
      if (pfad.empty()) return antwort->Success();
      pfad_ = Utf16FromUtf8(pfad);
      antwort->Success(Wert(flutter::EncodableMap{
          {Wert("pfad"), Wert(pfad)}, {Wert("verkleinerbar"), Wert(true)}}));
    } else if (was == "standbild") {
      Standbild(mit->LongValue(), antwort);
    } else if (was == "verkleinern") {
      Verkleinern(std::get<flutter::EncodableMap>(*mit), antwort);
    } else if (was == "kleinLesen") {
      const auto& liste = std::get<flutter::EncodableList>(*mit);
      const int64_t ab = liste[0].LongValue(), anzahl = liste[1].LongValue();
      const int64_t laenge = static_cast<int64_t>(klein_.size());
      if (ab < 0 || anzahl < 0 || ab > laenge || anzahl > laenge - ab) {
        return antwort->Success();
      }
      antwort->Success(Wert(Bytes(klein_.begin() + static_cast<ptrdiff_t>(ab),
                                  klein_.begin() +
                                      static_cast<ptrdiff_t>(ab + anzahl))));
    } else if (was == "abbrechen" || was == "freigeben") {
      if (abbruch_) *abbruch_ = true;
      if (was == "freigeben") {
        pfad_.clear();
        Bytes().swap(klein_);
      }
      antwort->Success();
    } else if (was == "abspielen") {
      Abspielen(mit->LongValue(), antwort);
    } else if (was == "schliessen") {
      video_->Schliessen();
      antwort->Success();
    } else {
      antwort->NotImplemented();
    }
  });
}

Film::~Film() {
  if (abbruch_) *abbruch_ = true;
  kanal_->SetMethodCallHandler(nullptr);
}

void Film::Erledigen(const Film* film, LPARAM l) {
  const std::unique_ptr<Aufgabe> aufgabe(reinterpret_cast<Aufgabe*>(l));
  if (film) (*aufgabe)();
}

void Film::Abspielen(int64_t laenge, Antwort antwort) {
  Video::Eigenes eigenes;
  eigenes.laenge = laenge;
  eigenes.lesen = [kanal = kanal_](int64_t ab, int64_t anzahl,
                                   std::function<void(const Bytes*)> fertig) {
    kanal->InvokeMethod(
        "daten", std::make_unique<Wert>(flutter::EncodableList{Wert(ab), Wert(anzahl)}),
        std::make_unique<flutter::MethodResultFunctions<Wert>>(
            [fertig](const Wert* wert) {
              fertig(wert ? std::get_if<Bytes>(wert) : nullptr);
            },
            [fertig](const auto&, const auto&, const auto*) { fertig(nullptr); },
            [fertig] { fertig(nullptr); }));
  };
  // Erst fragen: Ab jetzt laeuft beim Absender und hier die Zeit.
  eigenes.bereit = [kanal = kanal_](std::function<void(bool)> fertig) {
    kanal->InvokeMethod(
        "bereit", nullptr,
        std::make_unique<flutter::MethodResultFunctions<Wert>>(
            [fertig](const Wert* wert) {
              const bool* ja = wert ? std::get_if<bool>(wert) : nullptr;
              fertig(ja && *ja);
            },
            [fertig](const auto&, const auto&, const auto*) { fertig(false); },
            [fertig] { fertig(false); }));
  };
  eigenes.zu = [antwort](const std::string& fehler) {
    fehler.empty() ? antwort->Success() : antwort->Error("film", fehler);
  };
  eigenes.geht_nicht = GehtNicht();
  video_->Oeffnen(kSeite, std::move(eigenes));
}

void Film::Standbild(int64_t ms, Antwort antwort) {
  std::thread([haupt = haupt_, pfad = pfad_, ms, antwort] {
    Bytes bytes;
    try {
      winrt::init_apartment();
      bytes = StandbildHolen(pfad, ms);
    } catch (const winrt::hresult_error&) {
      // Dann bleibt die Vorschau leer.
    }
    ImHauptThread(haupt, [antwort, bytes = std::move(bytes)] {
      bytes.empty() ? antwort->Success() : antwort->Success(Wert(bytes));
    });
    winrt::uninit_apartment();
  }).detach();
}

void Film::Verkleinern(const flutter::EncodableMap& was, Antwort antwort) {
  const Plan plan = {static_cast<uint32_t>(Zahl(was, "breite")),
                     static_cast<uint32_t>(Zahl(was, "hoehe")),
                     static_cast<uint32_t>(Zahl(was, "bitrate")),
                     std::chrono::microseconds(Zahl(was, "von")),
                     std::chrono::microseconds(Zahl(was, "bis"))};
  if (abbruch_) *abbruch_ = true;
  abbruch_ = std::make_shared<std::atomic<bool>>(false);
  Bytes().swap(klein_);
  std::thread([this, haupt = haupt_, pfad = pfad_, plan, antwort,
               kanal = kanal_, abbruch = abbruch_] {
    auto bytes = std::make_shared<Bytes>();
    bool kaputt = false;
    try {
      winrt::init_apartment();
      *bytes = Umwandeln(pfad, plan, *abbruch, [haupt, kanal](double wert) {
        ImHauptThread(haupt, [kanal, wert] {
          kanal->InvokeMethod("fortschritt", std::make_unique<Wert>(wert));
        });
      });
    } catch (const winrt::hresult_error&) {
      kaputt = true;
    }
    // |this| gibt es noch, wenn das hier laeuft, siehe Erledigen.
    ImHauptThread(haupt, [this, antwort, bytes, kaputt, abbruch] {
      if (*abbruch) return antwort->Success();
      if (kaputt || bytes->empty()) {
        return antwort->Error("verkleinern",
                              Tr("Dieser PC kann das Video nicht verkleinern. "
                                 "K\xC3\xBCrzen geht aber.",
                                 "This PC can't shrink the video. But trimming "
                                 "works."));
      }
      klein_ = std::move(*bytes);
      antwort->Success(Wert(static_cast<int64_t>(klein_.size())));
    });
    winrt::uninit_apartment();
  }).detach();
}
