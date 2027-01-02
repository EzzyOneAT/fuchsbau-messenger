#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <string>
#include <vector>

// Creates a console for the process, and redirects stdout and stderr to
// it for both the runner and the Flutter library.
void CreateAndAttachConsole();

// Takes a null-terminated wchar_t* encoded in UTF-16 and returns a std::string
// encoded in UTF-8. Returns an empty std::string on failure.
std::string Utf8FromUtf16(const wchar_t* utf16_string);

// Das Gegenstueck dazu.
std::wstring Utf16FromUtf8(const std::string& utf8_string);

// Laeuft die App auf Englisch? Bis lib/geraetesprache.dart es sagt, gilt die
// Sprache von Windows.
extern bool englisch;

// Waehlt den Text in der Sprache der App.
template <typename Zeichen>
const Zeichen* Tr(const Zeichen* deutsch, const Zeichen* in_englisch) {
  return englisch ? in_englisch : deutsch;
}

// Gets the command line arguments passed in as a std::vector<std::string>,
// encoded in UTF-8. Returns an empty std::vector<std::string> on failure.
std::vector<std::string> GetCommandLineArguments();

#endif  // RUNNER_UTILS_H_
