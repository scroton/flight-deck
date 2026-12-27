// core/deck/version.hpp — THE ONE PLACE the native deck's version is written (windows/PACKAGING.md "Requests to
// the exe's owners" 2: "a version in one place").
//
// Plain #defines first, so a resource script can include this file too (windres / rc.exe define RC_INVOKED and
// must not see the C++ below):
//     #include "../../core/deck/version.hpp"
//     FILEVERSION CLAUDE_DECK_NATIVE_VERSION_COMMAS          PRODUCTVERSION CLAUDE_DECK_NATIVE_VERSION_COMMAS
//     VALUE "FileVersion", CLAUDE_DECK_NATIVE_VERSION        VALUE "ProductVersion", CLAUDE_DECK_NATIVE_VERSION_LABEL
// THE NUMBER PEOPLE SEE is the file VERSION at the repo root (2026-12-17: release 41 = 0.9.0, release 42 = 1.0.0).
// The two lines below say the same: windows/build.ps1 refuses to build when they do not, and windows/test/version.ps1
// fails. The release TAG (native-<date>-<commit>) is not this number and stays what every updater compares.
#pragma once

#define CLAUDE_DECK_NATIVE_VERSION "0.9.10"
#define CLAUDE_DECK_NATIVE_VERSION_COMMAS 0,9,10,0
// what the deck calls itself where the Electron deck's version could stand beside it (package.json's is the
// Electron app's): deck-state.json `deck.version`, the hello
#define CLAUDE_DECK_NATIVE_VERSION_LABEL CLAUDE_DECK_NATIVE_VERSION "-native"

#ifndef RC_INVOKED
namespace deck { namespace core {
constexpr const char* kNativeDeckNumber = CLAUDE_DECK_NATIVE_VERSION;          // "0.1.0": the exe's FileVersion, the package's name
constexpr const char* kNativeDeckVersion = CLAUDE_DECK_NATIVE_VERSION_LABEL;   // "0.9.0-native": DeckOptions::version
}}  // namespace deck::core
// THE BUILD: the commit's date and its short hash ("20261217-abcdef0", the release tag's own two parts), shown beside the
// number in Settings. windows/build.ps1 writes it to deck-build-id.h in its build folder and defines DECK_HAS_BUILD_ID for
// the shell (app.cpp) only; a build without it has none ("").
#if defined(DECK_HAS_BUILD_ID)
#include "deck-build-id.h"
#endif
#ifndef DECK_BUILD_ID
#define DECK_BUILD_ID ""
#endif
#endif
