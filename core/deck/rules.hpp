// core/deck/rules.hpp — the parts of main.js / lib/accounts.js / lib/platform.js the deck needs
// that are rules rather than plumbing, as PURE functions (no OS calls, so they are unit-tested directly):
//   - the spawn environment (baseEnv / envFor) and what a `newTile` spec means (newTileSpec / browserSpec);
//   - THE SEAM: claudeLaunch() builds exactly the { exe, args, env, cwd } spawnTile's Claude branch hands to
//     node-pty. LocalDeck calls it for every Claude start and then refuses to launch unless allowClaude is on;
//   - account discovery from the alias file's text (lib/accounts.js loadAccounts);
//   - the settings: DEFAULT_SETTINGS, the merge loadSettings does over a saved file, applySettings' validation.
#pragma once
#include "../third_party/nlohmann/json.hpp"
#include "../input/newline.hpp"
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace deck { namespace core {

using json = nlohmann::json;
using EnvList = std::vector<std::pair<std::string, std::string>>;   // NAME, value — in order, names exact-case as a JS object's keys

// ---- environment
// main.js baseEnv(): the parent's environment without any Claude session's markers (CLAUDECODE…, CLAUDE_…,
// AI_AGENT) and without NO_COLOR, plus CLAUDE_CODE_FORCE_SESSION_PERSISTENCE=1,
// CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1 (a moved session continues in place, no fork), TERM_PROGRAM=claude-deck,
// COLORTERM=truecolor.
EnvList baseEnv(const EnvList& parent);

// ---- accounts
// EVERY account is a row of the keyword file, and none is there without a line (2026-12-08: no main account). The
// account in Claude Code's STANDARD folder (~/.claude) is a row like the others, its line written with no
// CLAUDE_CONFIG_DIR (`alias claude='claude'`). `standard` is a launch fact and nothing else: Claude Code keeps its state
// file in the home folder when the variable is unset and in <dir>/.claude.json when it is set, so that row starts with it
// unset. It is not first, not hidden when others exist, and nothing falls back to it.
struct Account {
  std::string id;                         // the shortest keyword
  std::vector<std::string> aliases;
  std::string dir;                        // the folder Claude Code keeps it in
  bool standard = false;                  // that folder is Claude Code's own (~/.claude): started with no CLAUDE_CONFIG_DIR
  // filled by refreshAccounts (file reads; LocalDeck does them)
  json email;                             // null until logged in
  double contextWindow = 200000;
  json compact;                           // what its settings.json says of the auto-compact window (claudeCompactConf)
  std::string key, label;
  json abbr;
};
// lib/accounts.js parseAccounts over the alias file's text (missing file = ""): the accounts its lines name, in the
// order their folders first appear; none when it names none. `win`: the platform's path.normalize / path.join is
// path.win32's (else path.posix's: a Mac's account dirs keep their '/').
std::vector<Account> parseAccounts(const std::string& aliasFileText, const std::string& home, bool win = true);
std::string standardDirOf(const std::string& home, bool win);            // <home>/.claude, normalized
// Where an account's sign-in is written (its `oauthAccount`), in the order to read them: the first that names an e-mail
// wins. The standard folder's row (started with no CLAUDE_CONFIG_DIR) is Claude Code's HOME file `<home>/.claude.json`
// first, then `<dir>/.claude.json` (a plain `claude` login showed as not signed in before: release 41). A row whose
// folder is the standard one by another spelling (Windows: case, separators) is started WITH the variable, so its own
// file comes first, then the home file: the credentials are the same folder's either way.
std::vector<std::string> accountStateFiles(const Account& a, const std::string& home, bool win);
// A Claude session's AUTO-COMPACT WINDOW, in tokens: how full its context gets before Claude Code compacts it by
// itself, and what Claude Code's own status line counts the context against (code.claude.com, model-config, "Context
// window and auto-compaction"; 2026-12-29: a Sonnet 5.6 tile read 73 % at 300,000 tokens and was compacted at 368,000,
// while the deck counted against the account's 200,000 and held its note for 400,000).
//   claudeCompactConf: the parts of an account's settings.json that decide it: { model, env, window, models, off }.
//   claudeCompactWindow: for a session on `model` ("" = the account's own): settings.env's
//     CLAUDE_CODE_AUTO_COMPACT_WINDOW, else modelSettings[model].autoCompactWindow, else autoCompactWindow, else Claude
//     Code's default: 400,000 on the models with a 1M context of their own, 200,000 on the older ones (1,000,000 with
//     their [1m] suffix). Never over the model's context, never under 100,000. autoCompactEnabled false: the context
//     itself. The --autocompact flag and a project's or a managed settings file are not looked at.
json claudeCompactConf(const json& settings);
double claudeCompactWindow(const json& conf, const std::string& model);
// about where Claude Code then compacts (measured 2026-12-29 over six days of session records: 368,000 of 400,000,
// 967,000 to 974,000 of 1,000,000)
inline double claudeCompactAt(double window) { return window - 33000; }
// lib/accounts.js HEADER / lineOf / keywordOk / seedLine: the keyword file's header (its lines end "\n"), one keyword's
// line (rel: the folder as the file writes it), which keywords it may carry (`claude` only for the standard folder), and
// the line a deck's first start writes into a file that names no account at all
std::string aliasHeader(const std::string& product);
std::string aliasLine(const std::string& keyword, const std::string& rel, bool standard);
bool aliasKeywordOk(const std::string& keyword, bool standard);
std::string aliasSeedLine();
const Account* accountById(const std::vector<Account>& accounts, const std::string& idOrAlias);
json publicAccounts(const std::vector<Account>& accounts);   // [{ id, label, abbr, email, key, standard }]
json accountRows(const std::vector<Account>& accounts);      // [{ id, keywords, dir, email, label, standard }]
// main.js envFor(acct): baseEnv, with CLAUDE_CONFIG_DIR set to the account's dir (left unset for the standard folder)
EnvList envFor(const EnvList& parent, const Account& acct);
// path.normalize for a Windows path (separators, '.', '..')
std::string normalizeWinPath(const std::string& p);
// path.normalize on the platform: path.win32's (normalizeWinPath) or path.posix's
std::string normalizePath(const std::string& p, bool win);

// ---- what a view asked for (main.js newTileSpec + browserSpec)
struct TileSpec {
  std::string kind;                       // 'claude' | 'shell'
  json account, sessionId, cwd;           // as given (null when not)
  bool hasBrowser = false;                // the caller named the browser choice…
  json browser;                           // …as true, false or null
  json toJson() const;
};
TileSpec newTileSpec(const json& spec);   // throws std::runtime_error for kind 'cloud' (not in the native local deck) and an unknown kind

// ---- the Claude spawn (main.js spawnTile, the plain `claude` branch)
struct ClaudeLaunchInput {
  EnvList parentEnv;                      // process.env
  std::string claudeExe;                  // platform.claudeExe()
  Account account;
  std::string sessionId;                  // the tile's, or "" for a brand-new session
  bool transcriptExists = false;          // findTranscript(account.dir, sessionId): only then can it --resume
  std::optional<bool> browser;            // true --chrome, false --no-chrome, unset = the account's default
  std::optional<std::string> desk;        // a desk the on-call opened: CLAUDE_ONCALL_KIND=<desk>-desk
  std::string model, prompt;              // model: the start's own (a desk's) else the tile's; prompt: this start only (a desk's first message)
  std::string effort;                     // the tile's own --effort (tilemodel.hpp); "" = the account's default
  std::string name;                       // `--name <name>`, on a NEW session only (a launch page's Start: the session's own name, what /rename sets)
  // remote control (2026-12-17): true = `--remote-control`; false = `--settings {"remoteControlAtStartup":false}`, this start
  // only (the account's own settings.json may switch it on at every start: never edited); unset = as the account's settings say
  std::optional<bool> remote;
  std::string cwd;
  std::string freshUuid;                  // crypto.randomUUID(), used when sessionId is ""
  json stripEnv;                          // Settings > Providers: the variables kept out of Claude sessions (main.js envFor; none by default)
  bool isWin = true;                      // ... their names any case on Windows
};
struct ClaudeLaunch {
  std::string file;
  std::vector<std::string> args;
  EnvList env;
  std::string cwd;
  std::string sessionId;                  // what the tile's sessionId is after the spawn
};
ClaudeLaunch claudeLaunch(const ClaudeLaunchInput& in);

// lib/tuimode.js tuiFullscreen: the text of an account's settings.json -> true only when it asks for Claude Code's
// fullscreen renderer ("tui": "fullscreen"). Such an account's Claude sessions start with CLAUDE_CODE_NO_FLICKER=1
// (kTuiFullscreenEnv), which Claude Code ranks above its boot canary: a PC reset or a deck that died no longer makes
// the next session on that account come up in the classic renderer (2026-11-29, the On-call Desk). deck.cpp startTile.
extern const char* const kTuiFullscreenEnv;
bool tuiFullscreen(const std::string& settingsText);

// ---- settings
json defaultSettings(const std::string& home, const std::string& cwdOverride = "");   // main.js DEFAULT_SETTINGS
// loadSettings' merge: `saved` is the parsed settings.json (or an empty object). The phone token is NOT
// generated here (the caller does, it needs randomness).
json mergeSettings(const json& defaults, const json& saved);
// applySettings(s): validate what a view sent and return the next settings (never throws on odd input).
// `newPhoneToken` is used only when s.phone.newToken === true.
json applySettings(const json& defaults, const json& current, const json& s, const std::string& newPhoneToken);
json cleanPages(const json& list);
// lib/tilebuttons.js: the buttons a session tile's strip shows, { <id>: { on, label } } for every id; `base` is what a
// field that did not come in keeps (null = the defaults)
json defaultTileButtons();
json cleanTileButtons(const json& v, const json& base = json());
// lib/hibernate.js config(), as the settings store it
json hibernateConfigJson(const json& v);

// ---- the effort level's look, level by level (2026-12-17: "can we move more granular display of effort levels to
// user settings?"). settings.effortLook = { <level>: { show, color, motion } }, levels low medium high xhigh max ultracode:
//   show    "" (as settings.effortStyle says, tag | color | none) | "tag" | "color" | "both" | "none"
//   color   "" (the built-in one) | "#rrggbb": the tag's text (its border a darker mix of it) and the edge's colour, in
//           place of the built-in one - for max the rainbow, for ultracode the purple
//   motion  max's drift and ultracode's pulse (default true; the Animations setting must be on too)
// A missing object, level or field = exactly the look before it. Any other word a program reports looks as `high`.
extern const char* const kEffortLevels[6];
// what may be stored: the six levels only, each field checked (an unknown word, a bad colour dropped); a level whose
// fields are all the defaults is left out
json cleanEffortLook(const json& v);
struct EffortLook {
  std::string key;          // the entry it took ("" = no level: settings.effortStyle alone)
  bool tag = true, color = false;
  std::string colour;       // "" = the built-in one
  bool motion = true;
};
// one tile's: its level ("" = none reported) and whether ultracode is on
EffortLook effortLookFor(const json& settings, const std::string& level, bool ultracode);

// ---- the new-line keys of each kind of AI (2026-12-17; core/input/newline.hpp). settings.newlineKeys =
// { <kind>: { shiftEnter, backslashEnter } }, kinds claude agy codex grok; a missing kind or field = on. What may be stored:
// the four kinds only, booleans only, and `false` only (on is the default); backslashEnter only for a kind whose box
// Settings shows (Codex, Grok: newline.hpp backslashBoxShown) - Claude Code and agy make that new line themselves.
// A save carries the kinds it shows: each one that came replaces that kind's entry, the others are kept.
json cleanNewlineKeys(const json& incoming, const json& current);
input::NewlineKeys newlineKeysFor(const json& settings, const std::string& kind);

}}  // namespace deck::core
