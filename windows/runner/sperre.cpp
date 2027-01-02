#include "sperre.h"

#include <flutter/standard_method_codec.h>
#include <roapi.h>
#include <userconsentverifierinterop.h>
#include <windows.security.credentials.ui.h>
#include <wrl/client.h>
#include <wrl/wrappers/corewrappers.h>

#include <thread>
#include <utility>

#include "utils.h"

using ABI::Windows::Foundation::IAsyncOperation;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;
using namespace ABI::Windows::Security::Credentials::UI;

namespace {

enum Ergebnis : WPARAM { kNein, kJa, kFehlt };

// Wartet, bis Windows fertig ist. false bei einem Fehler.
template <typename T>
bool Warten(IAsyncOperation<T>* aufgabe, T* ergebnis) {
  ComPtr<IAsyncInfo> info;
  if (FAILED(aufgabe->QueryInterface(IID_PPV_ARGS(&info)))) return false;
  AsyncStatus stand = AsyncStatus::Started;
  while (SUCCEEDED(info->get_Status(&stand)) &&
         stand == AsyncStatus::Started) {
    ::Sleep(50);
  }
  return stand == AsyncStatus::Completed &&
         SUCCEEDED(aufgabe->GetResults(ergebnis));
}

Ergebnis Fragen(HWND fenster) {
  const HStringReference name(
      RuntimeClass_Windows_Security_Credentials_UI_UserConsentVerifier);
  ComPtr<IUserConsentVerifierStatics> pruefer;
  ComPtr<IUserConsentVerifierInterop> frager;
  ComPtr<IAsyncOperation<UserConsentVerifierAvailability>> vorher;
  UserConsentVerifierAvailability da = {};
  if (FAILED(::RoGetActivationFactory(name.Get(), IID_PPV_ARGS(&pruefer))) ||
      FAILED(pruefer.As(&frager)) ||
      FAILED(pruefer->CheckAvailabilityAsync(&vorher)) ||
      !Warten(vorher.Get(), &da)) {
    return kNein;
  }
  if (da == UserConsentVerifierAvailability_DeviceNotPresent ||
      da == UserConsentVerifierAvailability_NotConfiguredForUser ||
      da == UserConsentVerifierAvailability_DisabledByPolicy) {
    return kFehlt;
  }

  const wchar_t* titel = Tr(L"Fuchsbau entsperren", L"Unlock Fuchsbau");
  ComPtr<IAsyncOperation<UserConsentVerificationResult>> frage;
  UserConsentVerificationResult antwort = {};
  if (FAILED(frager->RequestVerificationForWindowAsync(
          fenster, HStringReference(titel).Get(),
          IID_PPV_ARGS(&frage))) ||
      !Warten(frage.Get(), &antwort)) {
    return kNein;
  }
  return antwort == UserConsentVerificationResult_Verified ? kJa : kNein;
}

}  // namespace

Sperre::Sperre(flutter::BinaryMessenger* bote, HWND haupt) {
  using Wert = flutter::EncodableValue;
  kanal_ = std::make_unique<flutter::MethodChannel<Wert>>(
      bote, "fuchsbau/sperre", &flutter::StandardMethodCodec::GetInstance());
  kanal_->SetMethodCallHandler([this, haupt](const auto& aufruf, auto antwort) {
    if (aufruf.method_name() != "fragen") {
      antwort->NotImplemented();
      return;
    }
    if (frage_) frage_->Success(Wert("nein"));
    frage_ = std::move(antwort);
    // Nebenher, damit das Fenster nicht einfriert.
    std::thread([haupt, nummer = ++nummer_] {
      const HRESULT start = ::RoInitialize(RO_INIT_MULTITHREADED);
      ::PostMessage(haupt, kFertig, Fragen(haupt), nummer);
      if (SUCCEEDED(start)) ::RoUninitialize();
    }).detach();
  });
}

void Sperre::Beantworten(WPARAM w, LPARAM l) {
  if (!frage_ || l != nummer_) return;
  const char* text = w == kJa ? "ja" : w == kFehlt ? "fehlt" : "nein";
  std::exchange(frage_, nullptr)->Success(flutter::EncodableValue(text));
}
