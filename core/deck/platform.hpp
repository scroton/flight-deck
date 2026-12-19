// core/deck/platform.hpp — lib/platform.js, the parts that are decisions rather than OS calls: which Claude
// binary, which shell, which bash, where userswitch and the alias file are, the window keys and their help, the
// font stack. PURE over Env (process.env, home, the platform's name) and Files (does this file exist).
// The OS calls of lib/platform.js are seams: killTree / processParents / consoleHosts -> ProcessList,
// readOAuth / credentialsStamp -> Credentials (core/deck/seams.hpp).
#pragma once
#include "seams.hpp"
#include <string>
#include <vector>

namespace deck { namespace core { namespace platform {

struct Shell { std::string file; std::vector<std::string> args; std::string name; };

std::string claudeExe(Env& env, Files& files, const std::string& override_ = "");     // CLAUDE_DECK_CLAUDE first
// Gemini's terminal agent `agy` (lib/platform.js agyExe), "" when it is not installed: Windows
// %LOCALAPPDATA%\agy\bin\agy.exe, elsewhere ~/.local/bin/agy. One stat, never a process. An override (CLAUDE_DECK_AGY:
// a test's fake, or a path that does not exist = no agy) is taken as it is, with no fallback.
std::string agyExe(Env& env, Files& files, const std::string& override_ = "");
// OpenAI's terminal agent `codex` (codex.hpp), "" when it is not installed. The npm install's own program, not its
// `codex.cmd` / node launcher (a pty runs a program; the launcher only sets two variables, which codex::launch sets):
// Windows %APPDATA%\npm\node_modules\@openai\codex\node_modules\@openai\codex-win32-<arch>\vendor\<triple>\bin\codex.exe;
// elsewhere ~/.local/bin/codex, /opt/homebrew/bin/codex, /usr/local/bin/codex. A stat a path, never a process. An
// override (CLAUDE_DECK_CODEX: a test's fake, or a path that does not exist = no codex) is taken as it is.
std::string codexExe(Env& env, Files& files, const std::string& override_ = "");
// xAI's terminal agent `grok` (Grok Build; grok.hpp), "" when it is not installed: <GROK_HOME, else ~/.grok>/bin/grok.exe
// on Windows, .../bin/grok elsewhere (cg/xai-grok-config/src/paths.rs:11-19; its installer puts it there). A stat, never a
// process. An override (CLAUDE_DECK_GROK: a test's fake, or a path that does not exist = no grok) is taken as it is.
std::string grokExe(Env& env, Files& files, const std::string& override_ = "");

// ---- finding the four programs (2026-12-17, "any AI": a person may have any of them, or none, in any place)
// Where a program was looked for and what was found: `path` "" = not found; `looked` = the places in the order they
// were tried, in words a person can read (a path, or "the PATH (n folders)"). Nothing is ever run: a stat a place.
// The order: the test's override (CLAUDE_DECK_<X>; taken as it is - any file, an empty one too; a path that is not a
// file = not found; a bare name is looked up on the PATH), else the path the person typed in Settings > Providers (`typed`; a path that is not a
// file is said and the search goes on), else the program's own install place(s) as above, else the PATH.
struct Found { std::string path; std::vector<std::string> looked; bool typedMissing = false; };
// `name` in each folder of the PATH (PATH, or Path on Windows; ';' there, ':' elsewhere), the first that is a REAL
// file: on Windows more than 0 bytes - an App Execution Alias (%LOCALAPPDATA%\Microsoft\WindowsApps) is a 0-byte link
// that only opens the Store. `folders` (when given) = how many folders the PATH named.
std::string onPath(Env& env, Files& files, const std::string& name, int* folders = nullptr);
// a file that a pty can start: there, not a folder, and on Windows not a 0-byte alias stub
bool realProgram(Env& env, Files& files, const std::string& path);
Found findClaude(Env& env, Files& files, const std::string& override_, const std::string& typed);
Found findAgy(Env& env, Files& files, const std::string& override_, const std::string& typed);
// Codex on the PATH: codex.exe, or the npm launcher codex.cmd whose own program is in the npm layout beside it (an npm
// with another prefix than %APPDATA%\npm)
Found findCodex(Env& env, Files& files, const std::string& override_, const std::string& typed);
Found findGrok(Env& env, Files& files, const std::string& override_, const std::string& typed);
// by kind: "claude" | "agy" | "codex" | "grok" (anything else: not found, nothing looked at)
Found findProgram(const std::string& kind, Env& env, Files& files, const std::string& override_, const std::string& typed);

Shell shellCommand(Env& env);                                                         // PowerShell on Windows, the login $SHELL elsewhere
std::string bashPath(Env& env, Files& files, const std::string& override_ = "");      // Git Bash on Windows
// the user's copy in ~/.local/bin, else <resources>/bin/userswitch (a packaged build), else <appDir>/bin/userswitch
std::string userswitchPath(Env& env, Files& files, const std::string& appDir, const std::string& resourcesDir = "");
struct AliasFiles { std::string primary; std::vector<std::string> extra; };
AliasFiles aliasFiles(Env& env, Files& files);                                         // USERSWITCH_ZSHRC, else ~/.claude-code-account-aliases
json keyHelp(const std::string& os);
std::string defaultFontStack(const std::string& os);
// The window keys (before-input-event). input: { key, code, control, shift, alt, meta }. An action name or "".
std::string keyAction(const std::string& os, const json& input);
// Not here: the macOS Keychain names (keychainServiceNames) — the Swift shell's Credentials seam owns that read.

}}}  // namespace deck::core::platform
