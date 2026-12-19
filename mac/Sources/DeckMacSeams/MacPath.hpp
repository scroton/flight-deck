// mac/Sources/DeckMacSeams/MacPath.hpp — the PURE half of the deck's PATH on a Mac (release 41, "any AI": Claude Code,
// agy, Codex and Grok found where a Mac has them). An app started from Finder gets launchd's short PATH
// (/usr/bin:/bin:/usr/sbin:/sbin); the login shell's environment (MacEnv, `$SHELL -l -c env`) adds what .zprofile says, but
// zsh's login shell does not read .zshrc, where many people put Homebrew, npm or a program's own folder. So the deck's PATH -
// which the core searches for the four programs (core/deck/platform.cpp findProgram) and which every session it starts
// inherits (an npm `codex` is `#!/usr/bin/env node`) - gets the usual places a Mac keeps programs in, AFTER whatever it
// already has (the person's own order wins): Homebrew on Apple silicon and on Intel, ~/.local/bin (Claude Code's and agy's
// installers), ~/.grok/bin (Grok's), ~/.npm-global/bin (an npm prefix in the home folder). Only folders that exist.
// THIS FILE IS BUILT AND TESTED ON WINDOWS (mac/Tests/bridge_test.cpp "mac path:"). MacEnv (PosixSeams.cpp) applies it.
#pragma once
#include <algorithm>
#include <functional>
#include <string>
#include <vector>

namespace deck { namespace mac {

// the places, in the order they are added
inline std::vector<std::string> macProgramFolders(const std::string& home) {
  std::vector<std::string> out = { "/opt/homebrew/bin", "/usr/local/bin" };
  if (!home.empty()) for (const char* d : { "/.local/bin", "/.grok/bin", "/.npm-global/bin" }) out.push_back(home + d);
  return out;
}

// `path` with each of those folders that `isDir` says exists and the PATH does not name yet (a trailing '/' ignored) added at
// its end, ':'-separated; an empty PATH starts from launchd's own
inline std::string macPathWithProgramFolders(const std::string& path, const std::string& home, const std::function<bool(const std::string&)>& isDir) {
  std::string out = path.empty() ? std::string("/usr/bin:/bin:/usr/sbin:/sbin") : path;
  std::vector<std::string> have; std::string cur;
  for (size_t i = 0; i <= out.size(); i++) {
    if (i == out.size() || out[i] == ':') {
      std::string d = cur; cur.clear();
      while (d.size() > 1 && d.back() == '/') d.pop_back();
      if (!d.empty()) have.push_back(d);
    } else cur += out[i];
  }
  for (const std::string& f : macProgramFolders(home)) {
    if (std::find(have.begin(), have.end(), f) != have.end() || !isDir(f)) continue;
    if (!out.empty() && out.back() != ':') out += ':';
    out += f; have.push_back(f);
  }
  return out;
}

}}  // namespace deck::mac
