#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // Auf Screenshots und Bildschirmaufnahmen ist das Fenster nur schwarz.
  ::SetWindowDisplayAffinity(GetHandle(), WDA_MONITOR);

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  melder_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "fuchsbau/melder",
      &flutter::StandardMethodCodec::GetInstance());
  melder_->SetMethodCallHandler([this](const auto& aufruf, auto antwort) {
    const std::string& was = aufruf.method_name();
    if (was == "melden") {
      Blinken(true);
      ::MessageBeep(MB_ICONASTERISK);
      antwort->Success();
    } else if (was == "weg") {
      Blinken(false);
      antwort->Success();
    } else if (was == "hintergrund") {
      // Windows trennt laufende Programme nicht vom Netz. Nichts zu tun.
      antwort->Success(flutter::EncodableValue(true));
    } else if (was == "webseite") {
      const auto& adresse = std::get<std::string>(*aufruf.arguments());
      // ShellExecute startet auch Programme. Darum nur echte Webseiten.
      const bool erlaubt = adresse.rfind("https://", 0) == 0 ||
                           adresse.rfind("http://", 0) == 0;
      // Es meldet Erfolg mit einer Zahl ueber 32.
      const bool offen =
          erlaubt && reinterpret_cast<INT_PTR>(::ShellExecuteW(
                         nullptr, L"open", Utf16FromUtf8(adresse).c_str(),
                         nullptr, nullptr, SW_SHOWNORMAL)) > 32;
      antwort->Success(flutter::EncodableValue(offen));
    } else {
      antwort->NotImplemented();
    }
  });

  sprache_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "fuchsbau/sprache",
      &flutter::StandardMethodCodec::GetInstance());
  sprache_->SetMethodCallHandler([](const auto& aufruf, auto antwort) {
    const auto* wert = std::get_if<bool>(aufruf.arguments());
    if (aufruf.method_name() != "englisch" || !wert) {
      antwort->NotImplemented();
      return;
    }
    englisch = *wert;
    antwort->Success();
  });

  bilder_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "fuchsbau/bilder",
      &flutter::StandardMethodCodec::GetInstance());
  bilder_->SetMethodCallHandler([this](const auto& aufruf, auto antwort) {
    if (aufruf.method_name() != "waehlen") {
      antwort->NotImplemented();
      return;
    }
    const std::string pfad =
        DateiWaehlen({Tr(L"Bilder (JPG, PNG, WebP)", L"Pictures (JPG, PNG, WebP)"),
                      L"*.jpg;*.jpeg;*.png;*.webp"});
    antwort->Success(pfad.empty() ? flutter::EncodableValue()
                                  : flutter::EncodableValue(pfad));
  });

  datei_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "fuchsbau/datei",
      &flutter::StandardMethodCodec::GetInstance());
  datei_->SetMethodCallHandler([this](const auto& aufruf, auto antwort) {
    // Lesen und Schreiben erledigt der Dart-Teil.
    const auto* was = std::get_if<flutter::EncodableMap>(aufruf.arguments());
    const bool speichern = aufruf.method_name() == "speichern";
    if (!was || (!speichern && aufruf.method_name() != "oeffnen")) {
      antwort->NotImplemented();
      return;
    }
    const auto text = [](const flutter::EncodableValue& wert) {
      return Utf16FromUtf8(std::get<std::string>(wert));
    };
    const auto& sorte = std::get<flutter::EncodableList>(
        was->at(flutter::EncodableValue("sorte")));
    const std::wstring beschreibung = text(sorte[0]);
    const std::wstring muster = text(sorte[1]);
    const COMDLG_FILTERSPEC art = {beschreibung.c_str(), muster.c_str()};
    const std::string pfad =
        speichern
            ? DateiWaehlen(art, text(was->at(flutter::EncodableValue("name"))),
                           text(was->at(flutter::EncodableValue("endung"))))
            : DateiWaehlen(art);
    antwort->Success(pfad.empty() ? flutter::EncodableValue()
                                  : flutter::EncodableValue(pfad));
  });

  ton_ = std::make_unique<Ton>(flutter_controller_->engine()->messenger());
  anruf_ = std::make_unique<Anruf>(flutter_controller_->engine()->messenger(),
                                   GetHandle());
  video_ = std::make_unique<Video>(flutter_controller_->engine()->messenger(),
                                   GetHandle());
  film_ = std::make_unique<Film>(
      flutter_controller_->engine()->messenger(), GetHandle(), video_.get(),
      [this] { return DateiWaehlen({L"Videos (MP4, MOV)", L"*.mp4;*.mov;*.m4v"}); });
  sperre_ = std::make_unique<Sperre>(flutter_controller_->engine()->messenger(),
                                     GetHandle());

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

std::string FlutterWindow::DateiWaehlen(const COMDLG_FILTERSPEC& art,
                                        const std::wstring& name,
                                        const std::wstring& endung) {
  IFileDialog* dialog = nullptr;
  if (FAILED(::CoCreateInstance(name.empty() ? CLSID_FileOpenDialog
                                             : CLSID_FileSaveDialog,
                                nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&dialog)))) {
    return "";
  }
  dialog->SetFileTypes(1, &art);
  if (!name.empty()) {
    dialog->SetFileName(name.c_str());
    dialog->SetDefaultExtension(endung.c_str());
  }

  std::string pfad;
  IShellItem* datei = nullptr;
  if (SUCCEEDED(dialog->Show(GetHandle())) &&
      SUCCEEDED(dialog->GetResult(&datei))) {
    PWSTR breit = nullptr;
    if (SUCCEEDED(datei->GetDisplayName(SIGDN_FILESYSPATH, &breit))) {
      pfad = Utf8FromUtf16(breit);
      ::CoTaskMemFree(breit);
    }
    datei->Release();
  }
  dialog->Release();
  return pfad;
}

void FlutterWindow::Blinken(bool an) {
  FLASHWINFO info = {};
  info.cbSize = sizeof(info);
  info.hwnd = GetHandle();
  info.dwFlags = an ? (FLASHW_TRAY | FLASHW_TIMERNOFG) : FLASHW_STOP;
  info.uCount = an ? 5 : 0;
  ::FlashWindowEx(&info);
}

void FlutterWindow::OnDestroy() {
  melder_ = nullptr;
  sprache_ = nullptr;
  bilder_ = nullptr;
  datei_ = nullptr;
  ton_ = nullptr;
  anruf_ = nullptr;
  film_ = nullptr;
  video_ = nullptr;
  sperre_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case Anruf::kAufgenommen:
      if (anruf_) anruf_->Weitergeben();
      return 0;
    case Film::kAufgabe:
      Film::Erledigen(film_.get(), lparam);
      return 0;
    case Sperre::kFertig:
      if (sperre_) sperre_->Beantworten(wparam, lparam);
      return 0;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
