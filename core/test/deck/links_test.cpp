// core/test/deck/links_test.cpp - core/deck/links.cpp against what the REAL lib/links.js answered:
// core/test/fixtures/deck/links.json, written by core/test/deck/gen-links.js. Plus the inbox over MemFiles.
#include "t.hpp"
#include "fakes.hpp"
#include "../../deck/links.hpp"
#include <deque>

void testLinksRules(const std::string& fixtures);

namespace {
struct SeqRandom : deck::core::Random {
  std::deque<std::string> hexes;
  std::string uuid() override { return "00000000-0000-4000-8000-000000000000"; }
  std::string hex(int) override { if (hexes.empty()) return "000000"; std::string h = hexes.front(); hexes.pop_front(); return h; }
};
std::vector<json> asVec(const json& a) { std::vector<json> v; for (const json& x : a) v.push_back(x); return v; }
json asArr(const std::vector<json>& v) { json a = json::array(); for (const json& x : v) a.push_back(x); return a; }
}

void testLinksRules(const std::string& fixtures) {
  if (!want("links")) return;
  using namespace deck::core;
  const json f = loadFixture(fixtures, "links");
  const double now = f["now"].get<double>();
  check("links tag", json(linkTag("a1b2c3")) == f["tag"], linkTag("a1b2c3"));
  { int i = 0; for (const json& c : f["channel"]) { const std::string got = linkChannelOf(c["a"], c["b"]); check("links channelOf #" + std::to_string(i++), json(got) == c["out"], got); } }
  { int i = 0; for (const json& c : f["text"]) { const std::string got = linkCleanText(c["v"], c["max"].get<size_t>()); check("links cleanText #" + std::to_string(i++) + " " + c["v"].dump().substr(0, 40), json(got) == c["out"], json(got).dump() + "  want " + c["out"].dump()); } }
  { int i = 0; for (const json& c : f["purpose"]) { const std::string got = linkCleanPurpose(c["v"]); check("links cleanPurpose #" + std::to_string(i++) + " " + c["v"].dump().substr(0, 40), json(got) == c["out"], json(got).dump() + "  want " + c["out"].dump()); } }
  { int i = 0; for (const json& c : f["load"]) { const json got = Links(c["v"]).toJSON(); check("links load #" + std::to_string(i++), got == c["out"], got.dump() + "  want " + c["out"].dump()); } }
  { Links links; SeqRandom rnd; int i = 0;
    for (const json& c : f["open"]) {
      for (const json& h : c["hex"]) rnd.hexes.push_back(h.get<std::string>());
      const json& k = c["call"];
      json got;
      try { got = links.open(k["a"].get<std::string>(), k["b"].get<std::string>(), k["channel"].get<std::string>(), k["by"].get<std::string>(), k["purpose"], now, rnd); }
      catch (const std::exception& e) { got = { { "error", e.what() } }; }
      check("links open #" + std::to_string(i) + " answer", got == c["out"], got.dump() + "  want " + c["out"].dump());
      check("links open #" + std::to_string(i++) + " store after", links.toJSON() == c["after"], links.toJSON().dump());
    }
    check("links forTile", asArr(links.forTile(f["forTile"]["tile"].get<std::string>())) == f["forTile"]["out"]);
    const json closed = links.close(f["close"]["id"].get<std::string>());
    check("links close: the link, the store after, a missing id", closed == f["close"]["out"] && links.toJSON() == f["close"]["after"] && links.close("nope").is_null() && f["close"]["missing"].is_null());
    const json dropped = asArr(links.dropTile(f["drop"]["tile"].get<std::string>()));
    check("links dropTile", dropped == f["drop"]["out"] && links.toJSON() == f["drop"]["after"], dropped.dump()); }
  for (const json& c : f["keep"]) {
    Links links(c["v"]);
    std::vector<std::string> gone; for (const json& g : c["gone"]) gone.push_back(g.get<std::string>());
    const json got = asArr(links.keepTiles([&](const std::string& id) { return std::find(gone.begin(), gone.end(), id) == gone.end(); }));
    check("links keepTiles", got == c["out"] && links.toJSON() == c["after"], got.dump());
  }
  { int i = 0; for (const json& c : f["describe"]) { const std::string got = linkDescribe(c["p"]); check("links describe #" + std::to_string(i++), json(got) == c["out"], got); } }
  { int i = 0; for (const json& c : f["header"]) { const std::string got = linkHeader(c["l"], c["from"]); check("links header #" + std::to_string(i++), json(got) == c["out"], got); } }
  // the id a side is named by is fixed when the link opens (0.9.2; Alex 2026-12-18: "its sender ID doesn't match the one
  // the deck gave when the link opened"; lib/links.js `name`, test/links-unit.js "link ids": the same cases)
  { Links ls; SeqRandom rnd; rnd.hexes.push_back("abc123");
    const json claude = { { "id", "tile-claude" }, { "kind", "claude" }, { "sessionId", "11111111-1111-4111-8111-111111111111" }, { "title", "Asker" } };
    json gem = { { "id", "tile-gemini" }, { "kind", "agy" }, { "sessionId", nullptr }, { "title", "VV Gemini" } };   // no conversation yet
    const json r = ls.open("tile-claude", "tile-gemini", "deck", "user", json(""), 1, rnd);
    const std::string id = r["link"]["id"].get<std::string>();
    ls.name(id, "tile-claude", linkWho(json::object(), claude)); ls.name(id, "tile-gemini", linkWho(json::object(), gem));
    const json l = *ls.get(id);
    const std::string promised = linkConnectText(l, claude, gem, json());
    gem["sessionId"] = "conv-9999";                                                                                 // its conversation exists now
    const std::string head = linkHeader(l, gem);
    check("links ids: the CONNECTED message promises the id the tile has when the link opens", promised.find("start with exactly: " + linkTag(id) + " from Gemini session tile-gemini.") != std::string::npos, promised.substr(0, 300));
    check("links ids: a later message carries that same id, though the tile has a conversation id by then", head == linkTag(id) + " from Gemini session tile-gemini (\"VV Gemini\")", head);
    check("links ids: the Claude side keeps its session id", linkHeader(l, claude).find(" from Claude session 11111111-1111-4111-8111-111111111111 ") != std::string::npos, linkHeader(l, claude));
    check("links ids: kept with the link through a save and a load", linkWho(*Links(ls.toJSON()).get(id), gem) == "tile-gemini" && linkWho(*Links(ls.toJSON()).get(id), claude) == "11111111-1111-4111-8111-111111111111");
    check("links ids: a link from before this (no ids kept) reads the id as it is now", linkWho(json{ { "id", "abc123" } }, gem) == "conv-9999");
    const json junk = Links(json::array({ json{ { "id", id }, { "a", "x" }, { "b", "y" }, { "named", json{ { "x", "kept" }, { "z", "not a side" }, { "y", 5 } } } } })).toJSON();
    check("links ids: loaded for the two sides only, texts only", junk.size() == 1 && junk[0]["named"].dump() == "{\"x\":\"kept\"}", junk.dump());
  }
  { int i = 0; for (const json& c : f["connect"]) { const std::string got = linkConnectText(c["l"], c["me"], c["other"], c["opener"]); check("links connectText #" + std::to_string(i++), json(got) == c["out"], got + "\n  want " + c["out"].get<std::string>()); } }
  { int i = 0; for (const json& c : f["message"]) { const std::string got = linkMessageText(c["l"], c["from"], c["body"]); check("links messageText #" + std::to_string(i++), json(got) == c["out"], got); } }
  { int i = 0; for (const json& c : f["closed"]) { const std::string got = linkClosedText(c["l"], c["other"], c["why"].get<std::string>()); check("links closedText #" + std::to_string(i++), json(got) == c["out"], got); } }
  { int i = 0; for (const json& c : f["list"]) {
      const json parties = c["parties"];
      const std::string got = linkListText(asVec(c["mine"]), c["me"].get<std::string>(), [&](const std::string& id) { for (const json& p : parties) if (p["id"] == id) return p; return json(); });
      check("links listText #" + std::to_string(i++), json(got) == c["out"], got + "\n  want " + c["out"].get<std::string>()); } }
  { const Links links(f["requestLinks"]); int i = 0;
    for (const json& c : f["requests"]) {
      const json got = linkCheckRequest(c["req"], f["requestTiles"], links, c["may"].get<bool>(), now);
      check("links checkRequest #" + std::to_string(i++) + " " + c["req"].dump().substr(0, 70), got == c["out"], got.dump().substr(0, 400) + "  want " + c["out"].dump().substr(0, 400)); } }
  for (const json& c : f["ids"]) check("links ID_RE " + c["id"].dump(), linkIdOk(c["id"].get<std::string>()) == c["ok"].get<bool>());
  for (const json& c : f["names"]) { std::string base; const bool ok = linkRequestName(c["n"].get<std::string>(), &base);
    check("links REQ_RE " + c["n"].get<std::string>().substr(0, 50), ok == c["ok"].get<bool>() && (!ok || json(base) == c["base"]), base); }

  // ---- the inbox over MemFiles (the Electron half: test/links-unit.js runs bin/deck-link against lib/links.js's)
  { fake::MemFiles files; fake::Clock clock; clock.t = now; files.clock = &clock;
    const std::string dir = "C:/state/links";
    std::vector<json> seen;
    LinksInbox inbox(files, clock, dir, [&](const json& raw) -> json {
      seen.push_back(raw);
      if (raw.value("op", "") == "boom") throw std::runtime_error("it broke");
      if (raw.value("text", "") == "refuse me") return { { "ok", false }, { "error", "no link zz for this session" } };
      return { { "ok", true }, { "note", "did " + raw.value("op", std::string("?")) } };
    });
    inbox.start();
    const std::string T = "0123abcd-0000-4000-8000-000000000001";
    auto put = [&](const std::string& base, const std::string& body) { files.write(dir + "/" + base + ".request.json", body); };
    put(T + ".1764795600000-a1b2c3", json({ { "tile", T }, { "key", "k" }, { "op", "send" }, { "link", "abcdef" }, { "text", "hello there" } }).dump());
    put(T + ".1764795600001-a1b2c4", json({ { "tile", T }, { "key", "k" }, { "op", "send" }, { "link", "zz" }, { "text", "refuse me" } }).dump());
    put(T + ".1764795600002-a1b2c5", json({ { "tile", "99999999-0000" }, { "key", "k" }, { "op", "list" } }).dump());
    put(T + ".1764795600003-a1b2c6", "not json");
    put(T + ".1764795600004-a1b2c7", json({ { "tile", T }, { "op", "boom" } }).dump());
    put(T + ".1764795600005-a1b2c8", "\xEF\xBB\xBF" + json({ { "tile", T }, { "op", "list" } }).dump());
    files.write(dir + "/stray.request.json", "{}");
    const auto answers = inbox.drain();
    auto res = [&](const std::string& n) { std::string b; files.read(dir + "/" + T + "." + n + ".result.json", b); return json::parse(b, nullptr, false); };
    check("links inbox: six requests answered, the stray name left alone", answers.size() == 6 && files.isFile(dir + "/stray.request.json"), std::to_string(answers.size()));
    check("links inbox: ok -> { ok, note, at }", res("1764795600000-a1b2c3") == json({ { "ok", true }, { "note", "did send" }, { "at", isoTime(now) } }));
    check("links inbox: a refusal -> { ok: false, error, at }", res("1764795600001-a1b2c4")["error"] == "no link zz for this session");
    check("links inbox: another tile than its file's name: refused unhandled", res("1764795600002-a1b2c5")["error"] == "the request names another tile than its file" && seen.size() == 4);
    check("links inbox: not JSON -> not a request", res("1764795600003-a1b2c6")["error"] == "not a request");
    check("links inbox: a throw -> its message", res("1764795600004-a1b2c7")["error"] == "it broke");
    check("links inbox: a BOM is skipped", res("1764795600005-a1b2c8")["note"] == "did list");
    bool leftover = false; for (const auto& n : files.list(dir)) if (n.find(".taken.json") != std::string::npos || (n.find(".request.json") != std::string::npos && n != "stray.request.json")) leftover = true;
    check("links inbox: no request or taken file left behind", !leftover);
    std::string log; files.read(dir + "/log.jsonl", log);
    check("links inbox: a log line per request, never a message's text", std::count(log.begin(), log.end(), '\n') == 6 && log.find("hello there") == std::string::npos && log.find("\"chars\":11") != std::string::npos, log);
    // a handler that answers later (the board's archive, looked at beside the main thread), and the log's end
    { bool later = true; std::string id; LinksInbox slow(files, clock, dir, [&](const json& raw) { id = raw.value("inbox", ""); return later ? json{ { "later", true } } : json{ { "ok", true } }; });
      put(T + ".1764795600006-a1b2c9", json({ { "tile", T }, { "op", "board.read" }, { "inbox", "its own word" } }).dump());
      const bool waits = slow.drain().empty() && id == T + ".1764795600006-a1b2c9" && files.isFile(dir + "/" + id + ".taken.json") && !files.isFile(dir + "/" + id + ".result.json");
      const bool other = slow.answer("not-one-of-its", json{ { "ok", true } }), took = slow.answer(id, json{ { "ok", true }, { "note", "found" } }), twice = slow.answer(id, json{ { "ok", true } });
      check("links inbox: a request answered later waits as taken, then has its answer, once", waits && !other && took && !twice && res("1764795600006-a1b2c9")["note"] == "found" && !files.isFile(dir + "/" + id + ".taken.json"));
      later = false; files.write(dir + "/log.jsonl", std::string((size_t)kLinksLogMax + 1, 'x'));
      put(T + ".1764795600007-a1b2ca", json({ { "tile", T }, { "op", "list" } }).dump()); slow.drain();
      std::string fresh; files.read(dir + "/log.jsonl", fresh);
      check("links inbox: at 2 MB the log becomes log.1.jsonl and a new one begins", std::count(fresh.begin(), fresh.end(), '\n') == 1 && files.stat(dir + "/log.1.jsonl").size == kLinksLogMax + 1); }
    clock.t = now + kLinksPruneMs + 1000;
    inbox.drain();
    check("links inbox: answers older than a day are pruned", !files.isFile(dir + "/" + T + ".1764795600000-a1b2c3.result.json")); }
}
