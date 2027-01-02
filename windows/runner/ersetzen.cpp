#include "ersetzen.h"

#include <windows.h>
#include <shellapi.h>

#include <cstdlib>
#include <filesystem>
#include <system_error>
#include <utility>

#include "utils.h"

namespace fs = std::filesystem;

namespace {

constexpr wchar_t kProgramm[] = L"fuchsbau_messenger.exe";

fs::path EigenerOrdner() {
  wchar_t pfad[MAX_PATH + 1] = {};
  ::GetModuleFileNameW(nullptr, pfad, MAX_PATH);
  return fs::path(pfad).parent_path();
}

// Beruehrt nur Dateien, die zum Programm gehoeren. Liegt im Ordner noch etwas
// anderes, bleibt es unveraendert.
bool Kopieren(const fs::path& quelle, const fs::path& ziel) {
  std::error_code fehler;
  std::vector<std::pair<fs::path, fs::path>> fertig;
  // Zuerst alles daneben ablegen. Fehlt Platz oder die Erlaubnis, merken wir
  // es hier, und die alte Version ist noch ganz.
  for (fs::recursive_directory_iterator it(quelle, fehler), ende;
       !fehler && it != ende; it.increment(fehler)) {
    const fs::path hin = ziel / it->path().lexically_relative(quelle);
    if (it->is_directory(fehler)) {
      fs::create_directories(hin, fehler);
      continue;
    }
    fs::path neu = hin;
    neu += L".neu";
    fertig.emplace_back(neu, hin);
    fs::copy_file(it->path(), neu, fs::copy_options::overwrite_existing, fehler);
    if (fehler) break;
  }
  if (fehler || fertig.empty()) {
    for (const auto& [neu, hin] : fertig) fs::remove(neu, fehler);
    return false;
  }
  // Dann schnell austauschen. Virenscanner halten Dateien manchmal kurz fest.
  for (const auto& [neu, hin] : fertig) {
    int versuche = 40;
    while (!::MoveFileExW(neu.c_str(), hin.c_str(), MOVEFILE_REPLACE_EXISTING)) {
      if (--versuche == 0) return false;
      ::Sleep(250);
    }
  }
  return true;
}

}  // namespace

bool Ersetzen(const std::vector<std::string>& argumente, int* ergebnis) {
  if (argumente.size() != 3 || argumente[0] != "--ersetzen") return false;
  *ergebnis = EXIT_FAILURE;
  const auto prozess = static_cast<DWORD>(std::atoi(argumente[1].c_str()));
  const fs::path ziel = fs::u8path(argumente[2]);
  std::error_code fehler;
  // Nur dort, wo wirklich schon ein Fuchsbau liegt.
  if (!fs::is_regular_file(ziel / kProgramm, fehler)) return true;

  if (const HANDLE alt = ::OpenProcess(SYNCHRONIZE, FALSE, prozess)) {
    ::WaitForSingleObject(alt, 30 * 1000);
    ::CloseHandle(alt);
  }
  if (Kopieren(EigenerOrdner(), ziel)) *ergebnis = EXIT_SUCCESS;
  if (prozess == 0) return true;  // nur in den Tests

  if (*ergebnis != EXIT_SUCCESS) {
    ::MessageBoxW(nullptr,
                  Tr(L"Das Update konnte nicht installiert werden. Darf das "
                     L"Programm in seinen eigenen Ordner schreiben?",
                     L"The update couldn't be installed. Is the program "
                     L"allowed to write to its own folder?"),
                  L"Fuchsbau Messenger", MB_ICONWARNING | MB_SETFOREGROUND);
  }
  ::ShellExecuteW(nullptr, nullptr, (ziel / kProgramm).c_str(), nullptr,
                  ziel.c_str(), SW_SHOWNORMAL);
  return true;
}
