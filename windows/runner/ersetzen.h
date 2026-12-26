#ifndef RUNNER_ERSETZEN_H_
#define RUNNER_ERSETZEN_H_

#include <string>
#include <vector>

// Zweiter Teil eines Updates (siehe lib/updater.dart): Die NEUE Version wurde
// mit "--ersetzen <Prozess> <Ordner>" gestartet. Sie wartet, bis die alte zu
// ist, kopiert sich an deren Stelle und startet sie neu.
// Gibt false zurueck, wenn das hier ein ganz normaler Start ist.
bool Ersetzen(const std::vector<std::string>& argumente, int* ergebnis);

#endif  // RUNNER_ERSETZEN_H_
