#include "video.h"

#include <WebView2EnvironmentOptions.h>
#include <flutter/standard_method_codec.h>
#include <shlwapi.h>
#include <wrl/event.h>

#include <algorithm>
#include <cwchar>
#include <utility>

#include "resource.h"
#include "utils.h"

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

namespace {

constexpr wchar_t kKlasse[] = L"FUCHSBAU_VIDEO";
// YouTube verlangt, dass sich die App zu erkennen gibt. Die Adresse gibt es
// nicht wirklich. Statt dort etwas zu laden, liefern wir unsere eigene Seite.
constexpr wchar_t kAbsender[] = L"https://io.github.ezzyoneat.fuchsbau-messenger/";
constexpr wchar_t kEigenes[] =
    L"https://io.github.ezzyoneat.fuchsbau-messenger/film";
constexpr UINT kKaputt = WM_APP + 1;
constexpr int64_t kStueck = 1024 * 1024;

const char* OhneWebView() {
  return Tr(
      "Das Video kann nicht abgespielt werden. Fehlt auf diesem PC vielleicht "
      "\"WebView2\" von Microsoft?",
      "The video can't be played. Is \"WebView2\" from Microsoft missing on "
      "this PC?");
}

}  // namespace

Video::Video(flutter::BinaryMessenger* bote, HWND haupt) : haupt_(haupt) {
  WNDCLASSW klasse = {};
  klasse.lpfnWndProc = Nachricht;
  klasse.hInstance = ::GetModuleHandle(nullptr);
  klasse.hIcon = ::LoadIcon(klasse.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
  klasse.hCursor = ::LoadCursor(nullptr, IDC_ARROW);
  klasse.hbrBackground = static_cast<HBRUSH>(::GetStockObject(BLACK_BRUSH));
  klasse.lpszClassName = kKlasse;
  ::RegisterClassW(&klasse);

  using Wert = flutter::EncodableValue;
  kanal_ = std::make_unique<flutter::MethodChannel<Wert>>(
      bote, "fuchsbau/video", &flutter::StandardMethodCodec::GetInstance());
  kanal_->SetMethodCallHandler([this](const auto& aufruf, auto antwort) {
    const auto* text = std::get_if<std::string>(aufruf.arguments());
    if (aufruf.method_name() != "abspielen" || !text) {
      antwort->NotImplemented();
      return;
    }
    const Antwort danach = std::move(antwort);
    Starten(*text, [danach](bool gut) {
      if (gut) {
        danach->Success();
      } else {
        danach->Error("webview2",
                      OhneWebView());
      }
    });
  });
}

Video::~Video() { Schliessen(); }

void Video::Oeffnen(const std::string& seite, Eigenes eigenes) {
  Schliessen();
  eigenes_ = std::move(eigenes);
  Starten(seite, [this](bool gut) {
    if (!gut && eigenes_) {
      std::exchange(eigenes_, std::nullopt)
          ->zu(OhneWebView());
    }
  });
}

void Video::Starten(const std::string& seite,
                    std::function<void(bool)> danach) {
  if (fenster_) Schliessen();
  const double faktor = ::GetDpiForWindow(haupt_) / 96.0;
  fenster_ = ::CreateWindowW(
      kKlasse, L"Fuchsbau Video", WS_OVERLAPPEDWINDOW, CW_USEDEFAULT,
      CW_USEDEFAULT, static_cast<int>(976 * faktor),
      static_cast<int>(579 * faktor), haupt_, nullptr,
      ::GetModuleHandle(nullptr), nullptr);
  ::SetWindowLongPtr(fenster_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
  ::SetWindowDisplayAffinity(fenster_, WDA_MONITOR);
  ::ShowWindow(fenster_, SW_SHOW);

  // Der Browser von Microsoft startet nebenbei. Bis er fertig ist, kann das
  // Fenster schon wieder zu sein.
  const HWND fenster = fenster_;
  const auto fertig = [this, fenster, danach](HRESULT ergebnis) {
    danach(SUCCEEDED(ergebnis));
    if (FAILED(ergebnis) && fenster_ == fenster) Schliessen();
    return S_OK;
  };

  wchar_t temp[MAX_PATH + 1] = {};
  ::GetTempPathW(MAX_PATH, temp);
  auto einstellungen = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
  einstellungen->put_AdditionalBrowserArguments(
      L"--autoplay-policy=no-user-gesture-required");
  const HRESULT start = ::CreateCoreWebView2EnvironmentWithOptions(
      nullptr, (std::wstring(temp) + L"FuchsbauVideo").c_str(),
      einstellungen.Get(),
      Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
          [this, fenster, fertig, seite](
              HRESULT ergebnis, ICoreWebView2Environment* umgebung) {
            if (FAILED(ergebnis) || fenster_ != fenster) return fertig(ergebnis);
            umgebung_ = umgebung;
            ComPtr<ICoreWebView2Environment10> neu;
            ComPtr<ICoreWebView2ControllerOptions> privat;
            if (FAILED(umgebung_.As(&neu)) ||
                FAILED(neu->CreateCoreWebView2ControllerOptions(&privat)) ||
                // Privat: Verlauf und Cookies werden nie gespeichert.
                FAILED(privat->put_IsInPrivateModeEnabled(TRUE))) {
              return fertig(E_NOINTERFACE);
            }
            const HRESULT weiter = neu->CreateCoreWebView2ControllerWithOptions(
                fenster, privat.Get(),
                Callback<
                    ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                    [this, fenster, fertig, seite](
                        HRESULT ergebnis, ICoreWebView2Controller* steuerung) {
                      if (FAILED(ergebnis)) return fertig(ergebnis);
                      if (fenster_ != fenster) {
                        steuerung->Close();
                        return fertig(S_OK);
                      }
                      steuerung_ = steuerung;
                      return fertig(Einrichten(seite));
                    })
                    .Get());
            return FAILED(weiter) ? fertig(weiter) : S_OK;
          })
          .Get());
  if (FAILED(start)) fertig(start);
}

HRESULT Video::Einrichten(const std::string& seite) {
  ComPtr<ICoreWebView2> web;
  ComPtr<ICoreWebView2_4> web4;
  ComPtr<ICoreWebView2Settings> regeln;
  EventRegistrationToken t;
  if (FAILED(steuerung_->get_CoreWebView2(&web)) ||
      FAILED(web.As(&web4)) || FAILED(web->get_Settings(&regeln)) ||
      FAILED(regeln->put_AreDevToolsEnabled(FALSE)) ||
      FAILED(regeln->put_AreDefaultContextMenusEnabled(FALSE)) ||
      FAILED(regeln->put_IsStatusBarEnabled(FALSE)) ||
      FAILED(regeln->put_IsWebMessageEnabled(eigenes_.has_value())) ||
      FAILED(regeln->put_AreHostObjectsAllowed(FALSE)) ||
      FAILED(web->AddWebResourceRequestedFilter(
          kAbsender, COREWEBVIEW2_WEB_RESOURCE_CONTEXT_DOCUMENT)) ||
      FAILED(web->add_WebResourceRequested(
          Callback<ICoreWebView2WebResourceRequestedEventHandler>(
              [this, seite](ICoreWebView2*,
                            ICoreWebView2WebResourceRequestedEventArgs* a) {
                COREWEBVIEW2_WEB_RESOURCE_CONTEXT art = {};
                a->get_ResourceContext(&art);
                if (art != COREWEBVIEW2_WEB_RESOURCE_CONTEXT_DOCUMENT) {
                  Liefern(a);
                  return S_OK;
                }
                ComPtr<IStream> inhalt;
                inhalt.Attach(::SHCreateMemStream(
                    reinterpret_cast<const BYTE*>(seite.data()),
                    static_cast<UINT>(seite.size())));
                ComPtr<ICoreWebView2WebResourceResponse> antwort;
                umgebung_->CreateWebResourceResponse(
                    inhalt.Get(), 200, L"OK",
                    L"Content-Type: text/html; charset=utf-8", &antwort);
                return a->put_Response(antwort.Get());
              })
              .Get(),
          &t)) ||
      // Links aus dem Player heraus fuehren nirgendwohin.
      FAILED(web->add_NavigationStarting(
          Callback<ICoreWebView2NavigationStartingEventHandler>(
              [](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* a) {
                LPWSTR ziel = nullptr;
                const bool gut = SUCCEEDED(a->get_Uri(&ziel)) &&
                                 ::wcscmp(ziel, kAbsender) == 0;
                ::CoTaskMemFree(ziel);
                return gut ? S_OK : a->put_Cancel(TRUE);
              })
              .Get(),
          &t)) ||
      FAILED(web->add_NewWindowRequested(
          Callback<ICoreWebView2NewWindowRequestedEventHandler>(
              [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* a) {
                return a->put_Handled(TRUE);
              })
              .Get(),
          &t)) ||
      FAILED(web->add_PermissionRequested(
          Callback<ICoreWebView2PermissionRequestedEventHandler>(
              [](ICoreWebView2*, ICoreWebView2PermissionRequestedEventArgs* a) {
                return a->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
              })
              .Get(),
          &t)) ||
      FAILED(web4->add_DownloadStarting(
          Callback<ICoreWebView2DownloadStartingEventHandler>(
              [](ICoreWebView2*, ICoreWebView2DownloadStartingEventArgs* a) {
                return a->put_Cancel(TRUE);
              })
              .Get(),
          &t)) ||
      FAILED(web->add_ContainsFullScreenElementChanged(
          Callback<ICoreWebView2ContainsFullScreenElementChangedEventHandler>(
              [this](ICoreWebView2* w, IUnknown*) {
                BOOL an = FALSE;
                w->get_ContainsFullScreenElement(&an);
                Vollbild(an);
                return S_OK;
              })
              .Get(),
          &t)) ||
      (eigenes_ && FAILED(EigenesEinrichten(web.Get())))) {
    return E_FAIL;
  }
  ::SendMessage(fenster_, WM_SIZE, 0, 0);  // Groesse uebernehmen
  return web->Navigate(kAbsender);
}

HRESULT Video::EigenesEinrichten(ICoreWebView2* web) {
  EventRegistrationToken t;
  const HRESULT ergebnis = web->AddWebResourceRequestedFilter(
      kEigenes, COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
  if (FAILED(ergebnis)) return ergebnis;
  return web->add_WebMessageReceived(
      Callback<ICoreWebView2WebMessageReceivedEventHandler>(
          [this](ICoreWebView2* w,
                 ICoreWebView2WebMessageReceivedEventArgs* a) {
            LPWSTR text = nullptr;
            if (!eigenes_ || FAILED(a->TryGetWebMessageAsString(&text))) {
              return S_OK;
            }
            const bool bereit = ::wcscmp(text, L"bereit") == 0;
            ::CoTaskMemFree(text);
            const HWND fenster = fenster_;
            if (!bereit) {
              // Nicht sofort: Der Player ist hier noch mitten in der Arbeit.
              ::PostMessage(fenster, kKaputt, 0, 0);
              return S_OK;
            }
            ComPtr<ICoreWebView2> player = w;
            eigenes_->bereit([this, fenster, player](bool ja) {
              if (fenster_ != fenster) return;
              if (ja) {
                player->PostWebMessageAsString(L"los");
              } else {
                Schliessen();
              }
            });
            return S_OK;
          })
          .Get(),
      &t);
}

// Der Player bittet um ein Stueck. Er sagt, ab welcher Stelle, und bekommt
// hoechstens 1 MB. Danach fragt er von selbst nach dem naechsten.
void Video::Liefern(ICoreWebView2WebResourceRequestedEventArgs* anfrage) {
  ComPtr<ICoreWebView2WebResourceRequest> bitte;
  ComPtr<ICoreWebView2HttpRequestHeaders> kopf;
  ComPtr<ICoreWebView2Deferral> spaeter;
  if (!eigenes_ || FAILED(anfrage->get_Request(&bitte)) ||
      FAILED(bitte->get_Headers(&kopf)) ||
      FAILED(anfrage->GetDeferral(&spaeter))) {
    return;
  }
  int64_t ab = 0, bis = eigenes_->laenge - 1;
  LPWSTR bereich = nullptr;
  if (SUCCEEDED(kopf->GetHeader(L"Range", &bereich)) && bereich) {
    wchar_t* rest = nullptr;
    if (::wcsncmp(bereich, L"bytes=", 6) == 0) {
      ab = ::_wcstoi64(bereich + 6, &rest, 10);
      if (*rest == L'-' && rest[1]) bis = ::_wcstoi64(rest + 1, nullptr, 10);
    }
    ::CoTaskMemFree(bereich);
  }
  bis = std::min({bis, ab + kStueck - 1, eigenes_->laenge - 1});
  if (ab < 0 || ab > bis) {
    spaeter->Complete();
    return;
  }
  ComPtr<ICoreWebView2WebResourceRequestedEventArgs> wer = anfrage;
  eigenes_->lesen(
      ab, bis - ab + 1,
      [umgebung = umgebung_, wer, spaeter, ab, bis,
       laenge = eigenes_->laenge](const std::vector<uint8_t>* bytes) {
        ComPtr<IStream> inhalt;
        ComPtr<ICoreWebView2WebResourceResponse> antwort;
        if (bytes) {
          inhalt.Attach(::SHCreateMemStream(bytes->data(),
                                            static_cast<UINT>(bytes->size())));
        }
        const std::wstring angaben =
            L"Content-Type: video/mp4\nAccept-Ranges: bytes\n"
            L"Cache-Control: no-store\nContent-Length: " +
            std::to_wstring(bis - ab + 1) + L"\nContent-Range: bytes " +
            std::to_wstring(ab) + L"-" + std::to_wstring(bis) + L"/" +
            std::to_wstring(laenge);
        if (SUCCEEDED(umgebung->CreateWebResourceResponse(
                inhalt.Get(), inhalt ? 206 : 404,
                inhalt ? L"Partial Content" : L"Not Found",
                inhalt ? angaben.c_str() : L"", &antwort))) {
          wer->put_Response(antwort.Get());
        }
        spaeter->Complete();
      });
}

void Video::Vollbild(bool an) {
  if (an) {
    ::GetWindowPlacement(fenster_, &platz_);
    MONITORINFO schirm = {sizeof(schirm)};
    ::GetMonitorInfo(::MonitorFromWindow(fenster_, MONITOR_DEFAULTTONEAREST),
                     &schirm);
    const RECT& r = schirm.rcMonitor;
    ::SetWindowLongPtr(fenster_, GWL_STYLE, WS_POPUP | WS_VISIBLE);
    ::SetWindowPos(fenster_, HWND_TOP, r.left, r.top, r.right - r.left,
                   r.bottom - r.top, SWP_FRAMECHANGED);
  } else {
    ::SetWindowLongPtr(fenster_, GWL_STYLE, WS_OVERLAPPEDWINDOW | WS_VISIBLE);
    ::SetWindowPlacement(fenster_, &platz_);
  }
}

void Video::Schliessen(const std::string& fehler) {
  if (steuerung_) steuerung_->Close();
  steuerung_.Reset();
  umgebung_.Reset();
  if (fenster_) {
    const HWND fenster = fenster_;
    fenster_ = nullptr;
    ::DestroyWindow(fenster);
  }
  if (eigenes_) std::exchange(eigenes_, std::nullopt)->zu(fehler);
}

LRESULT CALLBACK Video::Nachricht(HWND fenster, UINT was, WPARAM w, LPARAM l) {
  auto* video =
      reinterpret_cast<Video*>(::GetWindowLongPtr(fenster, GWLP_USERDATA));
  if (video && was == WM_CLOSE) {
    video->Schliessen();
    return 0;
  }
  if (video && was == kKaputt && video->eigenes_) {
    video->Schliessen(std::string(video->eigenes_->geht_nicht));
    return 0;
  }
  if (video && was == WM_SIZE && video->steuerung_) {
    RECT flaeche;
    ::GetClientRect(fenster, &flaeche);
    video->steuerung_->put_Bounds(flaeche);
  }
  return ::DefWindowProc(fenster, was, w, l);
}
