// core/test/deck/owntiles_test.cpp - core/deck/owntiles.{hpp,cpp}: which addresses a web tile may show, the two lists of
// the settings as they are checked and cleaned, how a program is found, and the reader of its title and bell. Pure: no
// deck, no process, no network. Section owntiles (Windows and POSIX).
#include "t.hpp"
#include "fakes.hpp"
#include "../../deck/owntiles.hpp"

using namespace deck::core;
using fake::P;

namespace {

bool win() { return !fake::posix(); }
std::string exe(const char* n) { return std::string(n) + (win() ? ".exe" : ""); }
json web(const json& id, const json& name, const json& url) { json o = json::object(); o["id"] = id; o["name"] = name; o["url"] = url; return o; }
json prog(const json& id, const json& name, const json& command) { json o = json::object(); o["id"] = id; o["name"] = name; o["command"] = command; return o; }
json listOf(const std::vector<json>& rows) { json a = json::array(); for (const json& r : rows) a.push_back(r); return a; }

void testAddresses() {
  using namespace owntiles;
  for (const char* u : { "https://a.example/app", "HTTPS://A.example:8443/", "https://a.example", "https://a.example?x=1", "https://a.example/@me" }) check(std::string("own web: taken: ") + u, webUrlOk(u));
  for (const std::string& u : { std::string("http://a.example/"), std::string("javascript:alert(1)"), std::string("file:///C:/x"), std::string("https://"), std::string("https:///x"), std::string("https://u:p@a.example/"),
      std::string("https://user@a.example/"), std::string("https://a.example/a b"), std::string("https://a.example/\"x"), std::string("https://a.example\\@b.example/"), std::string("https://a.example/\nx"),
      std::string("https://[::1]/"), std::string("https://a.example:0/"), std::string("https://a.example:99999/"), std::string("https://.a.example/"), std::string("https://a..example/"), std::string(" https://a.example/"), std::string() })
    check("own web: refused: " + json(u).dump(), !webUrlOk(u));
  check("own web: the site of a row: its host, lower case, no leading www.", webSite("https://WWW.A.example/app") == "a.example" && webSite("https://b.a.example/") == "b.a.example" && webSite("http://a.example/").empty());
  check("own web: www. before a whole top-level domain stays", webSite("https://www.example/") == "www.example");
  const std::string row = "https://www.a.example/app";
  check("own web: the page may go to its own host and its subdomains", webMayGo(row, "https://a.example/login") && webMayGo(row, "https://www.a.example/") && webMayGo(row, "https://cdn.a.example/x"));
  check("own web: ...and nowhere else", !webMayGo(row, "https://a.example.evil.example/") && !webMayGo(row, "https://nota.example/") && !webMayGo(row, "http://a.example/") && !webMayGo(row, "https://example/") && !webMayGo("", "https://a.example/"));
  check("own web: a one-word host has no subdomains", webMayGo("https://intranet/", "https://intranet/x") && !webMayGo("https://intranet/", "https://x.intranet/"));
  check("own web: the origin: scheme, host, port", originOf("https://A.example:8443/x?y") == "https://a.example:8443" && originOf("https://a.example:443/") == "https://a.example" && originOf("ftp://a.example").empty());
  check("own web: a frame inside the page: http, https, about, blob, data", webFrameOk("https://x.example/") && webFrameOk("about:blank") && webFrameOk("blob:https://x") && webFrameOk("data:text/html,x") && webFrameOk("HTTP://x")
    && !webFrameOk("file:///c:/x") && !webFrameOk("ms-settings:x") && !webFrameOk("nothing") && !webFrameOk(""));
}

void testLists() {
  using namespace owntiles;
  int made = 0;
  auto newId = [&made] { return "new" + std::to_string(++made); };
  // ---- checked (a save): the whole list or the first row that may not be kept, by its name
  check("own lists: an empty list may be saved", checkWeb(json::array()).empty() && checkPrograms(json::array()).empty());
  check("own lists: not a list: refused", !checkWeb(json("x")).empty() && !checkPrograms(json::object()).empty());
  check("own lists: an http address: refused by the row's name", checkWeb(listOf({ web("", "Calendar", "http://a.example/") })) == "\"Calendar\": the address must start with https://", checkWeb(listOf({ web("", "Calendar", "http://a.example/") })));
  check("own lists: a row with no name is told by its place", checkWeb(listOf({ web("", "ok", "https://a.example/"), web("", "", "") })).find("web page 2: ") == 0);
  check("own lists: a sign-in inside an address: refused", !checkWeb(listOf({ web("", "x", "https://u:p@a.example/") })).empty());
  check("own lists: a wrong type of a field: refused, never a throw", !checkWeb(listOf({ web("", 5, "https://a.example/") })).empty() && !checkWeb(listOf({ web("", "x", json::array()) })).empty() && !checkWeb(listOf({ json(7) })).empty()
    && !checkPrograms(listOf({ prog("", "x", json::object()) })).empty() && !checkPrograms(listOf({ json("node") })).empty());
  { json p = prog("", "x", "node"); p["args"] = "a b"; check("own lists: arguments as one text: refused", !checkPrograms(listOf({ p })).empty());
    p["args"] = listOf({ json("a"), json(1) }); check("own lists: an argument that is no text: refused", !checkPrograms(listOf({ p })).empty());
    p["args"] = json::array(); for (int i = 0; i < 33; i++) p["args"].push_back("a"); check("own lists: more than 32 arguments: refused", !checkPrograms(listOf({ p })).empty());
    p["args"] = listOf({ json(std::string(2001, 'a')) }); check("own lists: an argument over 2,000 characters: refused", !checkPrograms(listOf({ p })).empty());
    p["args"] = json::array(); p["cwd"] = "work\\x"; check("own lists: a folder that is no full path: refused", !checkPrograms(listOf({ p })).empty());
    p["cwd"] = "~/work"; check("own lists: a folder under home: taken", checkPrograms(listOf({ p })).empty(), checkPrograms(listOf({ p }))); }
  { json many = json::array(); for (int i = 0; i < 25; i++) many.push_back(web("", "p" + std::to_string(i), "https://a.example/")); check("own lists: more than 24 rows: refused", !checkWeb(many).empty()); }
  check("own lists: an address over 2,000 characters: refused", !checkWeb(listOf({ web("", "x", "https://a.example/" + std::string(2000, 'a')) })).empty());
  // ---- cleaned (what is kept)
  json rows = cleanWeb(listOf({ web("k3f9a1c2", "  Calendar  ", " https://a.example/app "), web("", "", "https://www.b.example/"), web("K3!", "c", "https://c.example/"), web("k3f9a1c2", "twice", "https://d.example/") }), newId);
  check("own lists: an id is kept; one that is missing, malformed or used twice is made", rows.size() == 4 && rows[0]["id"] == "k3f9a1c2" && rows[1]["id"] == "new1" && rows[2]["id"] == "new2" && rows[3]["id"] == "new3", rows.dump());
  check("own lists: names and addresses trimmed; no name: the address's host", rows[0]["name"] == "Calendar" && rows[0]["url"] == "https://a.example/app" && rows[1]["name"] == "b.example", rows.dump());
  rows = cleanWeb(listOf({ web("", "a", "https://a.example/"), web("", "b", "https://b.example/"), web("same2", "c", "https://c.example/") }), [] { return std::string("same"); });
  check("own lists: a maker that repeats itself still gives different ids, none of them a later row's own", rows[0]["id"] == "same" && rows[1]["id"] == "same3" && rows[2]["id"] == "same2", rows.dump());
  { json extra = web("a1", std::string(40, 'x') + "\x07", "https://a.example/"); extra["cookie"] = "no"; const json one = cleanWeb(listOf({ extra }), newId);
    check("own lists: a name of 24 at most, no control character, no field of anyone else's", one[0]["name"] == std::string(24, 'x') && one[0].size() == 3, one.dump()); }
  std::vector<std::string> dropped;
  rows = cleanWeb(listOf({ web("a1", "bad", "http://a.example/"), web("a2", "good", "https://a.example/") }), newId, &dropped);
  check("own lists: a hand-edited file's row that may not be kept is left out, and said", rows.size() == 1 && rows[0]["id"] == "a2" && dropped.size() == 1 && dropped[0].find("\"bad\"") == 0, rows.dump());
  { json p = prog("", "", "\"" + P("C:\\tools\\") + exe("chat") + "\""); p["remote"] = 1; p["args"] = listOf({ json("--x"), json("a b") });
    const json one = cleanPrograms(listOf({ p }), newId);
    check("own lists: a program: the quotes round its path go, its name is its file's without .exe, its arguments stay", one[0]["command"] == P("C:\\tools\\") + exe("chat") && one[0]["name"] == "chat" && one[0]["args"] == listOf({ json("--x"), json("a b") }) && one[0]["cwd"] == "", one.dump());
    check("own lists: only a literal true is the tick", one[0]["remote"] == false);
    p["remote"] = true; check("own lists: ...true is", cleanPrograms(listOf({ p }), newId)[0]["remote"] == true); }
  check("own lists: nothing at all: an empty list", cleanWeb(json(), newId) == json::array() && cleanPrograms(json("x"), newId) == json::array());
}

void testFindProgram() {
  fake::Env e; fake::MemFiles f;
  e.env = { { "PATH", P("C:\\stub") + (win() ? ";" : ":") + P("C:\\tools") } };
  auto find = [&](const std::string& c) { return owntiles::findProgram(c, e, f); };
  owntiles::Program p = find("node");
  check("own program: not on the PATH: said, with the name", p.path.empty() && p.why == "\"node\" was not found on this computer (looked through the PATH). Settings > Programs on this computer.", p.why);
  f.put(P("C:\\tools\\") + exe("node"), "MZ");
  p = find("node");
  check("own program: a bare name is found on the PATH (Windows: as name.exe)", p.path == P("C:\\tools\\") + exe("node") && p.why.empty(), p.path + p.why);
  check("own program: a full path, also inside quotes", find("\"" + P("C:\\tools\\") + exe("node") + "\"").path == P("C:\\tools\\") + exe("node"));
  f.put(P("C:\\home\\bin\\") + exe("mine"), "MZ");
  check("own program: ~/ is the home folder", fake::norm(find("~/bin/" + exe("mine")).path) == fake::norm(P("C:\\home\\bin\\") + exe("mine")), find("~/bin/" + exe("mine")).why);
  check("own program: a path that is not full: refused", find("tools/x").why == "\"tools/x\" is not a full path.", find("tools/x").why);
  check("own program: a full path with nothing there: said", find(P("C:\\tools\\") + exe("gone")).why.find("was not found on this computer") != std::string::npos);
  check("own program: nothing named: said", find("  ").path.empty() && !find("  ").why.empty());
  if (win()) {
    f.put(P("C:\\stub\\node.exe"), "");
    check("own program (Windows): a 0-byte alias earlier on the PATH is passed over", find("node").path == "C:\\tools\\node.exe", find("node").path);
    f.put("C:\\tools\\npm.cmd", "@echo off");
    check("own program (Windows): a name that is only a .cmd on the PATH: refused, with what to write", find("npm").path.empty() && find("npm").why.find("\"npm.cmd\" is a script.") == 0, find("npm").why);
    f.put("C:\\tools\\chat.mjs", "x");
    check("own program (Windows): a script by its path: refused, with what to write", find("C:\\tools\\chat.mjs").why == "\"chat.mjs\" is a script. Put its program in \"Program\" (node) and the file in \"Arguments\".", find("C:\\tools\\chat.mjs").why);
  } else {
    f.put("/tools/chat", "#!/bin/sh");
    check("own program (POSIX): a script with no ending is a program like another", find("chat").path == "/tools/chat");
  }
  check("own program: its name in words is its file's", owntiles::programName(P("C:\\tools\\node.exe")) == "node.exe");
}

void testStreamWatch() {
  using owntiles::StreamWatch;
  { StreamWatch s; const StreamWatch::Seen x = s.feed("a\x1b]0;(3) general\x07" "b"); check("own stream: a title that ends with BEL is no bell", x.title && *x.title == "(3) general" && !x.bell); }
  { StreamWatch s; const StreamWatch::Seen x = s.feed("\x1b]2;two\x1b\\"); check("own stream: a title ended by ESC \\", x.title && *x.title == "two" && !x.bell); }
  { StreamWatch s; const StreamWatch::Seen x = s.feed("hi\x07"); check("own stream: a bell in plain text", x.bell && !x.title); }
  { StreamWatch s; const StreamWatch::Seen x = s.feed("\x1b]52;c;aGk=\x07\x1b]8;;https://a.example/\x07"); check("own stream: another control string is neither a title nor a bell", !x.bell && !x.title); }
  { StreamWatch s; const StreamWatch::Seen x = s.feed("\x1bP1$r\x07x\x1b\\ok"); check("own stream: a BEL inside a device string is no bell", !x.bell && !x.title); }
  { const std::string all = "x\x1b]0;one\x07y\x1b]0;two\x1b\\z\x07"; StreamWatch s; std::string titles; int bells = 0;
    for (char c : all) { const StreamWatch::Seen x = s.feed(std::string(1, c)); if (x.title) titles += *x.title + "|"; if (x.bell) bells++; }
    check("own stream: cut at every byte: the same titles, one bell", titles == "one|two|" && bells == 1, titles + std::to_string(bells)); }
  { StreamWatch s; const StreamWatch::Seen a = s.feed("\x1b]0;" + std::string(5000, 'x')); const StreamWatch::Seen b = s.feed("\x07"), c = s.feed("\x07");
    check("own stream: a title of 5,000 is cut at 200, and the bell after it is a bell", !a.title && !a.bell && b.title && b.title->size() == 200 && !b.bell && c.bell && !c.title); }
  { StreamWatch s; const StreamWatch::Seen x = s.feed("\x1b]0;a\tb\x07"); check("own stream: no control character in a title", x.title && *x.title == "ab", x.title ? *x.title : std::string()); }
  { StreamWatch s; const StreamWatch::Seen x = s.feed("\x1b]0;\x07"); check("own stream: an empty title clears it", x.title && x.title->empty()); }
  check("own words: the line at the end, with its code", owntiles::endedText(3) == "\r\n[claude-deck] the program has ended (exit code 3). Press Enter to start it again.\r\n");
}

}  // namespace

void testOwnTiles() { testAddresses(); testLists(); testFindProgram(); testStreamWatch(); }
