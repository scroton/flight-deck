// core/test/deck/t.hpp — what the two halves of the deck test share.
#pragma once
#include "../../third_party/nlohmann/json.hpp"
#include "../../deck/edition.hpp"
#include "../../deck/hash.hpp"
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>

using json = nlohmann::json;

extern int passed, failed;
extern std::string only, lastCheck;
inline void check(const std::string& name, bool ok, const std::string& got = "") {
  lastCheck = name;
  if (ok) { ++passed; return; }
  ++failed;
  std::printf("FAIL  %s%s%s\n", name.c_str(), got.empty() ? "" : "\n      ", got.substr(0, 900).c_str());
  std::fflush(stdout);
}
// DECK_TEST_TRACE set: each scenario's name as it begins (stderr), to see which one takes the time or the memory
inline void began(const char* name) { static const bool on = std::getenv("DECK_TEST_TRACE") != nullptr; if (on) { std::fprintf(stderr, "%s\n", name); std::fflush(stderr); } }
inline bool want(const char* section) { return only.empty() || only == section; }
inline json loadFixture(const std::string& dir, const char* name) {
  std::ifstream f(dir + "/" + name + ".json", std::ios::binary);
  if (!f) { std::printf("cannot open fixture %s/%s.json\n", dir.c_str(), name); std::exit(2); }
  std::stringstream ss; ss << f.rdbuf();
  return json::parse(ss.str());
}
inline std::string unhex(const std::string& h) {
  std::string out;
  auto v = [](char c) { return c <= '9' ? c - '0' : (c | 32) - 'a' + 10; };
  for (size_t i = 0; i + 1 < h.size(); i += 2) out += (char)(v(h[i]) * 16 + v(h[i + 1]));
  return out;
}
inline std::string str(const json& v) { return v.is_string() ? v.get<std::string>() : std::string(); }
// a recorded route body's { length, sha256 } as THIS edition serves it: the fixtures are the Electron deck's, whose
// token page says "Flight Deck: this link needs its token"; the public build names itself there (core/deck/edition.hpp)
inline std::pair<size_t, std::string> editionBody(const json& res) {
  std::pair<size_t, std::string> out{ res["length"].get<size_t>(), str(res["sha256"]) };
  const std::string from = "Flight Deck: this link needs its token", to = std::string(deck::edition::kProductName) + ": this link needs its token";
  std::string t = str(res.contains("text") ? res["text"] : json());
  if (from == to || t.find(from) == std::string::npos) return out;
  for (size_t at = t.find(from); at != std::string::npos; at = t.find(from, at + to.size())) t.replace(at, from.size(), to);
  return { t.size(), deck::core::hexOf(deck::core::sha256(t)) };
}

// whether a served `body` is the recorded one: byte for byte, or with its line ends as the recording checkout had them. The
// route fixtures were recorded on Windows, where git checks the pages out with CRLF; a Mac or Linux checkout serves the same
// files with LF (29 "route" checks failed on the Mac for that alone, 2026-12-17). So the body is also tried with every lone
// LF made CRLF, and with every CRLF made LF: either checkout passes, and any other difference still fails.
inline bool sameBody(const std::string& body, const json& res) {
  const auto eb = editionBody(res);
  auto is = [&](const std::string& b) { return b.size() == eb.first && deck::core::hexOf(deck::core::sha256(b)) == eb.second; };
  if (is(body)) return true;
  std::string crlf; crlf.reserve(body.size() + body.size() / 16);
  for (size_t i = 0; i < body.size(); i++) { if (body[i] == '\n' && (i == 0 || body[i - 1] != '\r')) crlf += '\r'; crlf += body[i]; }
  if (crlf != body && is(crlf)) return true;
  std::string lf; lf.reserve(body.size());
  for (size_t i = 0; i < body.size(); i++) if (!(body[i] == '\r' && i + 1 < body.size() && body[i + 1] == '\n')) lf += body[i];
  return lf != body && is(lf);
}

void testScenarios(const std::string& fixtures, const std::string& repoRoot);   // deck_scenarios.cpp
void testServer(const std::string& fixtures, const std::string& repoRoot);      // deck_server.cpp
void testAsks(const std::string& fixtures);                                     // asks_test.cpp      (lib/asks.js)
void testViewer(const std::string& fixtures);                                   // viewer_test.cpp    (lib/viewer.js)
void testDeskOpen(const std::string& fixtures);                                 // deskopen_test.cpp  (lib/deskopen.js)
void testLinksRules(const std::string& fixtures);                               // links_test.cpp (lib/links.js)
void testTileModelRules(const std::string& fixtures);                           // tilemodel_test.cpp (lib/tilemodel.js)
void testPauseRules(const std::string& fixtures);                              // pause_test.cpp     (lib/pause.js)
void testPrompts(const std::string& fixtures);                                  // prompts_test.cpp   (core/deck/prompts: lib/prompts.js's twin), section prompts
void testSkills();                                                               // skills_test.cpp    (core/deck/skills: lib/skills.js's twin, and the deck's two calls), section skills
void testSkillDrafts();                                                          // skilldrafts_test.cpp (core/deck/skilldrafts: a session's draft skill, approved by the person; section skills)
void testDiverge(const std::string& fixtures);                                    // diverge_test.cpp   (lib/diverge.js)
void testTuiMode(const std::string& fixtures);                                  // tuimode_test.cpp   (lib/tuimode.js)
void testCloud(const std::string& fixtures);                                    // cloud_test.cpp     (lib/cloud.js)
void testAgy(const std::string& fixtures);                                      // agy_test.cpp       (lib/agy.js, lib/agyusage.js)
void testCodex(const std::string& fixtures);                                    // codex_test.cpp     (core/deck/codex.cpp: no JS twin yet)
void testGrok(const std::string& fixtures);                                     // grok_test.cpp      (core/deck/grok.cpp: from Grok's source, no JS twin)
void testAnyAiScenarios(const std::string& root);                                                       // anyai_scenarios.cpp (release 41: no Claude, the four found anywhere; section deck)
void testGrokScenarios();                                                        // grok_scenarios.cpp (the deck around it, section deck)
void testKeysScenarios();                                                        // keys_scenarios.cpp (a plain claude login, new-line keys, Codex's question as buttons; section deck)
void testAgentLinksScenarios();                                                  // agentlinks_scenarios.cpp (release 41: sleep, links, queue, auditors; section deck)
void testAgentAccountScenarios();                                                // accounts_scenarios.cpp: Codex and Grok accounts (section deck)
void testProviders(const std::string& fixtures);                                // providers_test.cpp (lib/providers.js)
void testAccountRules(const std::string& fixtures);                             // accountrules_test.cpp (lib/accountrules.js)
void testRemoteRules(const std::string& fixtures);                              // remoterule_test.cpp: lib/remoterule.js, lib/driverrule.js, and the deck under them
void testParity(const std::string& fixtures);                                   // deck_parity_test.cpp: those four as the deck uses them
void testAskCards(const std::string& fixtures);                                 // askcards_test.cpp: core/deck/askcards (the native ask cards: page.html's logic)
int askCardsEmit(const std::string& page, const std::string& steps, const std::string& out);   // askcards_test.cpp: deck-test <fx> <repo> askcards-emit ...
void testHostingAndOptions(const std::string& fixtures);                        // hosting_test.cpp: core/deck/options + core/deck/hosting (sections options, hosting)
void testOneDeck(const std::string& fixtures);                                  // onedeck_test.cpp: core/deck/onedeck (lib/onedeck.js), section onedeck
void testOwnTiles();                                                             // owntiles_test.cpp: core/deck/owntiles (the web tile's and the program tile's rules), section owntiles
void testRunPageScenarios();                                                     // runpage_scenarios.cpp: a page whose button runs commands (section runpage, and deck)
void testBoardScenarios();                                                       // board_scenarios.cpp: the board (core/deck/board.hpp)
void testOwnTilesScenarios();                                                    // owntiles_scenarios.cpp: the deck around them (section deck)
