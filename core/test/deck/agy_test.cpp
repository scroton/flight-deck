// core/test/deck/agy_test.cpp - core/deck/agy.cpp against what the REAL lib/agy.js and lib/agyusage.js answered:
// core/test/fixtures/deck/agy.json, written by core/test/deck/gen-agy.js (regenerate after either changed). The functions
// that read files run over MemFiles holding the generator's store as it was. The deck around them (the gm button, the
// spawn, save / restore / refresh, the claim, the meta, the poller, an absent agy) is deck_scenarios.cpp "agy".
#include "t.hpp"
#include "fakes.hpp"
#include "../../deck/agy.hpp"
#include "../../deck/auditors.hpp"

void testAgy(const std::string& fixtures);

namespace {
using namespace deck::core;

std::string s(const json& v) { return v.is_string() ? v.get<std::string>() : std::string(); }
EnvList envOf(const json& pairs) { EnvList e; for (const json& p : pairs) e.emplace_back(p[0].get<std::string>(), p[1].get<std::string>()); return e; }
json pairsOf(const EnvList& e) { json a = json::array(); for (const auto& kv : e) a.push_back(json::array({ kv.first, kv.second })); return a; }
void load(fake::MemFiles& m, const json& store) {
  const json& f = store.contains("files") ? store["files"] : json::object();
  for (auto it = f.begin(); it != f.end(); ++it) {
    m.put(it.key(), s(it.value()["text"]), it.value().value("mtimeMs", 0.0));
    m.files[fake::norm(it.key())].birth = it.value().value("birthMs", 0.0);
  }
  if (store.contains("dirs")) for (const json& d : store["dirs"]) m.dirs.insert(fake::norm(d.get<std::string>()));
}
json viewJson(const agy::View& v) {
  json tasks = json::array(); for (const agy::Task& t : v.tasks) { json j = { { "id", t.id }, { "at", t.at } }; if (t.due != 0) j["due"] = t.due; tasks.push_back(j); }
  return { { "size", v.size }, { "title", v.title }, { "lastText", v.lastText }, { "textAt", v.textAt }, { "last", v.last }, { "lastAt", v.lastAt },
    { "prompt", v.hasPrompt ? json{ { "kind", v.promptKind }, { "at", v.promptAt } } : json() }, { "tasks", tasks },
    { "compactedAt", v.compactedAt }, { "checkpoint", v.checkpoint } };
}
agy::View viewOf(const json& p) {
  agy::View v; v.size = p["size"].get<double>(); v.title = p["title"].get<std::string>(); v.lastText = p["lastText"].get<std::string>();
  v.textAt = p.value("textAt", 0.0); v.last = p.value("last", std::string()); v.lastAt = p.value("lastAt", 0.0);
  if (p.contains("prompt") && p["prompt"].is_object()) { v.hasPrompt = true; v.promptKind = p["prompt"]["kind"].get<std::string>(); v.promptAt = p["prompt"]["at"].get<double>(); }
  if (p.contains("tasks")) for (const json& t : p["tasks"]) v.tasks.push_back({ t["id"].get<std::string>(), t["at"].get<double>(), t.value("due", 0.0) });
  v.compactedAt = p.value("compactedAt", 0.0); v.checkpoint = p.value("checkpoint", false);
  return v;
}
json optS(const std::optional<std::string>& o) { return o ? json(*o) : json(); }
json statusJson(const std::optional<agy::Status>& st) {
  if (!st) return json();
  const agy::Status& x = *st;
  return { { "tile", x.tile }, { "conversationId", optS(x.conversationId) }, { "state", optS(x.state) }, { "agentState", optS(x.agentState) },
    { "model", optS(x.model) }, { "effort", optS(x.effort) }, { "contextPct", x.contextPct ? json(*x.contextPct) : json() }, { "quota", x.quota },
    { "at", x.at }, { "mtimeMs", x.mtimeMs }, { "file", x.file } };
}
std::optional<agy::Status> statusFrom(const json& j) {
  if (j.is_null()) return std::nullopt;
  agy::Status x;
  x.tile = s(j["tile"]); x.file = s(j["file"]); x.mtimeMs = j["mtimeMs"].is_number() ? j["mtimeMs"].get<double>() : 0; x.at = j["at"].get<double>();
  auto o = [&](const char* k) { return j[k].is_string() ? std::optional<std::string>(j[k].get<std::string>()) : std::nullopt; };
  x.conversationId = o("conversationId"); x.state = o("state"); x.agentState = o("agentState"); x.model = o("model"); x.effort = o("effort");
  if (j["contextPct"].is_number()) x.contextPct = j["contextPct"].get<double>();
  x.quota = j["quota"];
  return x;
}
std::vector<agy::ClaimTile> tilesOf(const json& a) {
  std::vector<agy::ClaimTile> v;
  for (const json& t : a) {
    agy::ClaimTile c; c.id = s(t["id"]); c.conversationId = s(t.value("conversationId", json()));
    c.startedAt = t.value("startedAt", json(0)).is_number() ? t.value("startedAt", json(0)).get<double>() : 0;
    c.submitAt = t.value("submitAt", json(0)).is_number() ? t.value("submitAt", json(0)).get<double>() : 0;
    c.rc = t.value("rc", json(false)) == json(true);
    if (t.contains("seen") && t["seen"].is_array()) { c.hasSeen = true; for (const json& n : t["seen"]) c.seen.insert(n.get<std::string>()); }
    v.push_back(c);
  }
  return v;
}
json claimsJson(const std::vector<agy::Claim>& cs) { json a = json::array(); for (const auto& c : cs) a.push_back({ { "id", c.id }, { "conversationId", c.conversationId } }); return a; }
std::string cut(const json& v) { return v.dump().substr(0, 140); }
}  // namespace

void testAgy(const std::string& fixtures) {
  if (!want("agy")) return;
  const json f = loadFixture(fixtures, "agy");
  { json se = json::array(); for (const auto& n : agy::secretEnv()) se.push_back(n); check("agy: SECRET_ENV", se == f["secretEnv"], se.dump()); }
  check("agy: DEFAULTS", agy::defaults() == f["defaults"], agy::defaults().dump());
  // a tile's own remote control (lib/agy.js planRemote / remoteOf; 2026-12-11)
  { const std::optional<bool> none, on = true, off = false;
    const agy::RemotePlan a = agy::planRemote(none, json(true)), b2 = agy::planRemote(on, json(true)), c2 = agy::planRemote(on, json()), d2 = agy::planRemote(off, json(false)), e2 = agy::planRemote(none, json());
    check("agy planRemote: on from none changes; on from on does not; as Settings from on changes; off from off does not; none from none does not",
      a.ok && a.own == on && a.changed && b2.ok && !b2.changed && c2.ok && !c2.own && c2.changed && d2.ok && d2.own == off && !d2.changed && e2.ok && !e2.changed);
    check("agy planRemote: anything else is refused", !agy::planRemote(none, json("yes")).ok && !agy::planRemote(none, json(1)).ok
      && agy::planRemote(none, json("yes")).error == "remote control is on, off, or as Settings (true, false or null)");
    check("agy remoteOf: the tile's own value wins; none follows Settings; Settings absent is off",
      agy::remoteOf(on, json{ { "remoteControl", false } }) && !agy::remoteOf(off, json{ { "remoteControl", true } }) && agy::remoteOf(none, json{ { "remoteControl", true } })
      && !agy::remoteOf(none, json{ { "remoteControl", false } }) && !agy::remoteOf(none, json::object()) && !agy::remoteOf(none, json())); }
  // stderrTail: the same vectors as test/agy-unit.js (2026-12-11)
  { std::string twenty, want15; for (int k = 1; k <= 20; k++) { twenty += "L" + std::to_string(k) + "\n"; if (k >= 6) want15 += (k > 6 ? "\r\n" : "") + ("L" + std::to_string(k)); }
    check("agy stderrTail: empty", agy::stderrTail("").empty() && agy::stderrTail("\n\r\n\n").empty());
    check("agy stderrTail: one line", agy::stderrTail("a\n") == "a");
    check("agy stderrTail: CR LF in, CR LF out, trailing blank lines dropped", agy::stderrTail("a\r\nb\r\n\r\n") == "a\r\nb");
    check("agy stderrTail: the last 15 lines", agy::stderrTail(twenty) == want15, agy::stderrTail(twenty));
    check("agy stderrTail: over 2000 bytes with no line end: the last 2000", agy::stderrTail(std::string(2500, 'x')) == std::string(2000, 'x'));
    check("agy stderrTail: over 2000 bytes: from the first whole line", agy::stderrTail(std::string(1500, 'A') + "\n" + std::string(1500, 'B') + "\nC\n") == std::string(1500, 'B') + "\r\nC");
    check("agy stderr: the remote-control refusal is recognised", agy::stderrShowsRemoteControlRefused("{\"error\":{\"code\":429,\"message\":\"x\",\"status\":\"RESOURCE_EXHAUSTED\"}}") && !agy::stderrShowsRemoteControlRefused("Read Loop (req 51): err=context canceled")); }
  check("agy: the claim windows", agy::CLAIM_BEFORE_MS == f["claimMs"]["before"].get<double>() && agy::CLAIM_AFTER_MS == f["claimMs"]["after"].get<double>() && agy::CLAIM_RC_MS == f["claimMs"]["rc"].get<double>());
  int i = 0;
  for (const json& c : f["settingsOf"]) { const json got = agy::settingsOf(c["in"]); check("agy settingsOf #" + std::to_string(i++) + " " + cut(c["in"]), got == c["out"], got.dump()); }
  i = 0;
  for (const json& c : f["startFolder"]) {
    fake::MemFiles m; json store = { { "dirs", c["dirs"] } }; if (c.contains("files")) store["files"] = c["files"]; load(m, store);
    const std::string got = agy::startFolder(c["s"], s(c["home"]), m);
    check("agy startFolder #" + std::to_string(i++), got == s(c["out"]), got);
  }
  i = 0;
  for (const json& c : f["dirs"]) {
    fake::Env e; e.env.clear(); for (auto it = c["env"].begin(); it != c["env"].end(); ++it) e.env.emplace_back(it.key(), it.value().get<std::string>());
    check("agy conversationsDir #" + std::to_string(i), agy::conversationsDir(e, s(c["home"])) == s(c["conversations"]), agy::conversationsDir(e, s(c["home"])));
    check("agy statusDir #" + std::to_string(i++), agy::statusDir(e, s(c["home"])) == s(c["status"]), agy::statusDir(e, s(c["home"])));
  }
  i = 0;
  for (const json& c : f["stripEnv"]) { const json got = pairsOf(agy::stripEnv(envOf(c["env"]), c["names"], c["isWin"].get<bool>())); check("agy stripEnv #" + std::to_string(i++), got == c["out"], got.dump()); }
  i = 0;
  for (const json& c : f["launch"]) {
    const agy::Launch l = agy::launch("C:\\L\\agy\\bin\\agy.exe", s(c["conversationId"]), envOf(c["env"]), c["settings"], c["isWin"].get<bool>(), s(c["tileId"]));
    const json got = { { "file", l.file }, { "args", l.args }, { "env", pairsOf(l.env) } };
    check("agy launch #" + std::to_string(i++) + " " + cut(c["settings"]) + " " + cut(c["conversationId"]), got == c["out"], got.dump());
  }
  for (const json& c : f["isConversationId"]) check("agy isConversationId " + c["id"].dump(), agy::isConversationId(s(c["id"])) == c["out"].get<bool>());
  i = 0;
  for (const json& c : f["claimConversations"]) {
    agy::FileTimes files; for (const json& p : c["files"]) files[p[0].get<std::string>()] = p[1].get<double>();
    const json got = claimsJson(agy::claimConversations(tilesOf(c["tiles"]), files));
    check("agy claimConversations #" + std::to_string(i++), got == c["out"], got.dump());
  }
  for (const json& c : f["seenNames"]) {
    agy::FileTimes files; for (const json& p : c["files"]) files[p[0].get<std::string>()] = p[1].get<double>();
    std::set<std::string> want; for (const json& n : c["out"]) want.insert(n.get<std::string>());
    check("agy seenNames (lower-cased)", agy::seenNames(files) == want);
  }
  i = 0;
  for (const json& c : f["listConversations"]) {
    fake::MemFiles m; load(m, c["store"]);
    agy::FileTimes known; for (const json& p : c["known"]) known[p[0].get<std::string>()] = p[1].get<double>();
    agy::FileTimes want; for (const json& p : c["out"]) want[p[0].get<std::string>()] = p[1].get<double>();
    const agy::FileTimes got = agy::listConversations(s(c["dir"]), known, m);
    json g = json::array(); for (const auto& kv : got) g.push_back(json::array({ kv.first, kv.second }));
    check("agy listConversations #" + std::to_string(i++), got == want, g.dump());
  }
  check("agy transcriptPath", agy::transcriptPath(s(f["transcriptPath"]["conv"]), s(f["transcriptPath"]["id"])) == s(f["transcriptPath"]["out"]), agy::transcriptPath(s(f["transcriptPath"]["conv"]), s(f["transcriptPath"]["id"])));
  i = 0;
  for (const json& c : f["transcriptView"]) {
    fake::MemFiles m; load(m, c["store"]);
    agy::View prev; const bool hasPrev = !c["prev"].is_null();
    if (hasPrev) prev = viewOf(c["prev"]);
    const json got = viewJson(agy::transcriptView(s(c["file"]), hasPrev ? &prev : nullptr, m));
    check("agy transcriptView #" + std::to_string(i++), got == c["out"], got.dump().substr(0, 300));
  }
  check("agy titlePath", agy::titlePath(s(f["titlePath"]["conv"]), s(f["titlePath"]["id"])) == s(f["titlePath"]["out"]), agy::titlePath(s(f["titlePath"]["conv"]), s(f["titlePath"]["id"])));
  i = 0;
  for (const json& c : f["ownTitle"]) {
    fake::MemFiles m; load(m, c["store"]);
    agy::OwnTitle prev; const bool hasPrev = !c["prev"].is_null();
    if (hasPrev) { prev.mtimeMs = c["prev"]["mtimeMs"].get<double>(); prev.size = c["prev"]["size"].get<double>(); prev.title = c["prev"]["title"].get<std::string>(); }
    const agy::OwnTitle o = agy::ownTitle(s(c["file"]), hasPrev ? &prev : nullptr, m);
    const json got = { { "mtimeMs", o.mtimeMs }, { "size", o.size }, { "title", o.title } };
    check("agy ownTitle #" + std::to_string(i++), got == c["out"], got.dump().substr(0, 300));
  }
  // agy's own name for the conversation (annotations/<id>.pbtxt). Not in lib/agy.js, so these are written here and
  // not generated
  check("agy renamePath", agy::renamePath(joinPath("H", "conversations"), "abc") == joinPath(joinPath("H", "annotations"), "abc.pbtxt"), agy::renamePath(joinPath("H", "conversations"), "abc"));
  // whose name it is (0.9.14): agy's history.jsonl holds the person's /rename lines
  check("agy historyPath", agy::historyPath(joinPath("H", "conversations")) == joinPath("H", "history.jsonl"), agy::historyPath(joinPath("H", "conversations")));
  {
    const auto line = [](const std::string& display, const std::string& conv, bool slash = true) {
      json o = { { "display", display }, { "timestamp", 1798358892630.0 }, { "workspace", "C:\\w" }, { "conversationId", conv } };
      if (slash) o["type"] = "slash_command";
      return o.dump() + "\n";
    };
    fake::MemFiles m;
    agy::RenameBy b = agy::renameBy("h.jsonl", "c1", "Shelf count", nullptr, m);
    check("agy renameBy: no history file - not known as the person's", !b.person && b.title == "Shelf count" && b.size == -1, std::to_string(b.size));
    std::string h = line("count the shelf", "c1", false) + line("/rename Shelf count", "c2") + line("/rename Other name", "c1");
    m.put("h.jsonl", h, 5);
    b = agy::renameBy("h.jsonl", "c1", "Shelf count", &b, m);
    check("agy renameBy: another conversation's /rename of the name, and this one's of another name - not the person's", !b.person && b.size == (double)h.size(), std::to_string(b.size));
    m.watch = true; m.own.clear();
    b = agy::renameBy("h.jsonl", "c1", "Shelf count", &b, m);
    size_t reads = 0; for (const std::string& c : m.own) if (c.compare(0, 5, "read ") == 0) reads++;
    m.watch = false;
    check("agy renameBy: the file as it was - not read again", !b.person && reads == 0 && m.own.size() == 1, std::to_string(m.own.size()));
    h += line("/rename   Shelf count  ", "c1");
    m.put("h.jsonl", h, 6);
    b = agy::renameBy("h.jsonl", "c1", "Shelf count", &b, m);
    check("agy renameBy: the person's /rename of exactly this name arrives - theirs (blanks round it do not count)", b.person && b.size == (double)h.size(), std::to_string(b.size));
    m.put("h.jsonl", h + line("/rename Later name", "c1"), 7);
    b = agy::renameBy("h.jsonl", "c1", "Shelf count", &b, m);
    check("agy renameBy: known as theirs, it stays so while it is the name (the file is not looked at)", b.person, "");
    b = agy::renameBy("h.jsonl", "c1", "Quiet Shelf Tally", &b, m);
    check("agy renameBy: a new name nobody typed - agy's own", !b.person && b.title == "Quiet Shelf Tally", b.title);
    b = agy::renameBy("h.jsonl", "c1", "Later name", &b, m);
    check("agy renameBy: a new name that the newest /rename gave - theirs", b.person, "");
    b = agy::renameBy("h.jsonl", "c1", "Shelf count", nullptr, m);
    check("agy renameBy: an earlier /rename's name, a later one typed since - not theirs", !b.person, "");
    const std::string half = "{\"display\":\"/rename Half\",\"conversationId\":\"c9";
    m.put("h.jsonl", h + half, 8);
    b = agy::renameBy("h.jsonl", "c9", "Half", nullptr, m);
    check("agy renameBy: a last line still being written - not yet, and read again from its start", !b.person && b.size == (double)h.size(), std::to_string(b.size));
    m.put("h.jsonl", h + half + "\",\"type\":\"slash_command\"}\n", 9);
    b = agy::renameBy("h.jsonl", "c9", "Half", &b, m);
    check("agy renameBy: ...and once it is whole, theirs", b.person, "");
    check("agy renameBy: no name, or no conversation - nothing to ask", !agy::renameBy("h.jsonl", "c1", "", nullptr, m).person && !agy::renameBy("h.jsonl", "", "Shelf count", nullptr, m).person, "");
  }
  {
    struct Case { const char* what; std::string text; std::string want; };
    const std::vector<Case> cases = {
      { "the field as agy writes it", "title:\"Workshop \xC2\xB7 2 Gemini\"  last_user_view_time:{seconds:1798387994  nanos:190277200}  marked_as_unread:false", "Workshop \xC2\xB7 2 Gemini" },
      { "alone, as right after a /rename", "title:\"Shelf count\"", "Shelf count" },
      { "octal bytes, an escaped quote and a backslash", "title: \"Caf\\303\\251 \\\"north\\\" a\\\\b\"\n", "Caf\xC3\xA9 \"north\" a\\b" },
      { "hex and u escapes, single quotes", "title:'\\x41\\u00E9\\U0001f600 it\\'s'", "A\xC3\xA9\xF0\x9F\x98\x80 it's" },
      { "strings side by side are one", "title: \"Shelf \" 'count'\nmarked_as_unread: false", "Shelf count" },
      { "not the word inside another string, nor inside a group", "note:\"title:\\\"no\\\"\" inner { title:\"nor this\" } title:\"Yes\"", "Yes" },
      { "after a comment line", "# title:\"no\"\ntitle:\"Yes\"", "Yes" },
      { "one line: a line break ends it, a tab is a space", "title:\"First\\tline\\nsecond\"", "First line" },
      { "no such field", "last_user_view_time:{seconds:5}", "" },
      { "a title that is no string", "title: 5 marked_as_unread:false", "" },
      { "bytes that are no UTF-8 become U+FFFD", "title:\"a\\377b\"", "a\xEF\xBF\xBD" "b" },
    };
    for (const Case& c : cases) {
      fake::MemFiles m; m.put("ann.pbtxt", c.text, 5);
      const agy::OwnTitle o = agy::renamedTitle("ann.pbtxt", nullptr, m);
      check(std::string("agy renamedTitle: ") + c.what, o.title == c.want && o.mtimeMs == 5 && o.size == (double)c.text.size(), o.title);
    }
    fake::MemFiles m;
    agy::OwnTitle o = agy::renamedTitle("ann.pbtxt", nullptr, m);
    check("agy renamedTitle: no file - nothing", o.title.empty() && o.mtimeMs == -1, o.title);
    m.put("ann.pbtxt", "title:\"Shelf count\"", 5);
    const agy::OwnTitle first = agy::renamedTitle("ann.pbtxt", nullptr, m);
    m.put("ann.pbtxt", "title:\"Shelf cou", 6);
    o = agy::renamedTitle("ann.pbtxt", &first, m);
    check("agy renamedTitle: a file that ends inside the title - what was known stays, to be read again", o.title == "Shelf count" && o.mtimeMs == 5, o.title);
    o = agy::renamedTitle("ann.pbtxt", nullptr, m);
    check("agy renamedTitle: ...and with nothing known, nothing", o.title.empty() && o.mtimeMs == -1, o.title);
    m.put("ann.pbtxt", "", 7);
    o = agy::renamedTitle("ann.pbtxt", &first, m);
    check("agy renamedTitle: an empty file - what was known stays", o.title == "Shelf count" && o.mtimeMs == 5, o.title);
    m.put("ann.pbtxt", "title: ", 8);
    o = agy::renamedTitle("ann.pbtxt", &first, m);
    check("agy renamedTitle: the field's name and the file ends - what was known stays", o.title == "Shelf count" && o.mtimeMs == 5, o.title);
    m.put("ann.pbtxt", "title:\"Other name\"", 9);
    o = agy::renamedTitle("ann.pbtxt", &first, m);
    check("agy renamedTitle: a changed file is read", o.title == "Other name" && o.mtimeMs == 9, o.title);
    agy::OwnTitle kept = o; kept.title = "not read again";
    o = agy::renamedTitle("ann.pbtxt", &kept, m);
    check("agy renamedTitle: the same time and size - not read again", o.title == "not read again", o.title);
    m.put("ann.pbtxt", "marked_as_unread:false", 10);
    o = agy::renamedTitle("ann.pbtxt", &kept, m);
    check("agy renamedTitle: a whole file with no title - the name is gone", o.title.empty() && o.mtimeMs == 10, o.title);
    m.files.erase(fake::norm("ann.pbtxt"));
    o = agy::renamedTitle("ann.pbtxt", &kept, m);
    check("agy renamedTitle: the file gone - nothing", o.title.empty() && o.mtimeMs == -1, o.title);
  }
  i = 0;
  for (const json& c : f["promptText"]) { const std::string got = agy::promptText(c["in"]); check("agy promptText #" + std::to_string(i++) + " " + cut(c["in"]), got == s(c["out"]), got); }
  for (const json& c : f["statusFileFor"]) {
    const std::string got = agy::statusFileFor(s(c["dir"]), s(c["tile"]["id"]), s(c["tile"]["conversationId"]));
    check("agy statusFileFor " + cut(c["tile"]), got == s(c["out"]), got);
  }
  i = 0;
  for (const json& c : f["statusOf"]) {
    fake::MemFiles m; m.put(s(c["file"]), c["in"].dump(), 7);
    const json got = statusJson(agy::readStatus(s(c["file"]), std::nullopt, m));
    check("agy statusOf #" + std::to_string(i++) + " " + cut(c["in"]), got == c["out"], got.dump());
  }
  i = 0;
  for (const json& c : f["statusUsage"]) {
    fake::MemFiles m; m.put("C:\\s.json", c["in"].dump(), 1);
    const std::optional<agy::Status> st = agy::readStatus("C:\\s.json", std::nullopt, m);
    const json got = agy::statusUsage(st ? &*st : nullptr);
    check("agy statusUsage #" + std::to_string(i++) + " " + cut(c["in"]["quota"]), got == c["out"], got.dump());
  }
  check("agy statusUsage(null) is null", agy::statusUsage(nullptr).is_null());
  i = 0;
  for (const json& c : f["readStatus"]) {
    fake::MemFiles m; load(m, c["store"]);
    const json got = statusJson(agy::readStatus(s(c["file"]), statusFrom(c["prev"]), m));
    check("agy readStatus step " + std::to_string(i++), got == c["out"], got.dump());
  }
  i = 0;
  for (const json& c : f["claimByStatus"]) {
    fake::MemFiles m; load(m, c["store"]);
    const json got = claimsJson(agy::claimByStatus(s(c["dir"]), tilesOf(c["tiles"]), m));
    check("agy claimByStatus #" + std::to_string(i++), got == c["out"], got.dump());
  }
  i = 0;
  for (const json& seq : f["watchPermission"]) {
    std::string tail; int k = 0;
    for (const json& st : seq) {
      const agy::Watch w = agy::watchPermission(tail, s(st["chunk"]));
      check("agy watchPermission #" + std::to_string(i) + "." + std::to_string(k++), w.waiting == st["waiting"].get<bool>() && w.tail == s(st["tail"]), json(w.tail).dump().substr(0, 200));
      tail = w.tail;
    }
    i++;
  }
  i = 0;
  for (const json& c : f["parseUsage"]) { const json got = agy::parseUsage(s(c["text"])); check("agy parseUsage #" + std::to_string(i++), got == c["out"], got.dump()); }
  // ---- special prompts and auditors on a Gemini tile: agy's prompt, its turn, an auditor's --add-dir and wording
  i = 0;
  for (const json& c : f["promptVisible"]) check("agy promptVisible #" + std::to_string(i++) + " " + cut(c["recent"]), agy::promptVisible(s(c["recent"])) == c["out"].get<bool>());
  i = 0;
  for (const json& c : f["taskName"]) check("agy taskName " + c["id"].dump(), agy::taskName(s(c["id"])) == s(c["out"]), agy::taskName(s(c["id"])));
  i = 0;
  for (const json& c : f["quiet"]) {
    agy::View v; const bool has = c["view"].is_object(); if (has) v = viewOf(c["view"]);
    const agy::Quiet q = agy::quiet(s(c["turn"]), has ? &v : nullptr, c["startedAt"].get<double>(), c["now"].get<double>(), c["screenBusy"].get<bool>());
    const json got = { { "status", q.status }, { "tasks", q.tasks } };
    check("agy quiet #" + std::to_string(i++), got == c["out"], got.dump() + " want " + c["out"].dump());
  }
  i = 0;
  for (const json& c : f["busyVisible"]) check("agy busyVisible #" + std::to_string(i++), agy::busyVisible(s(c["recent"])) == c["out"].get<bool>(), cut(c["recent"]));
  i = 0;
  for (const json& c : f["turnOf"]) {
    agy::Status st; if (c["live"].is_object() && c["live"]["state"].is_string()) st.state = c["live"]["state"].get<std::string>();
    const std::string got = agy::turnOf(c["running"].get<bool>(), c["waiting"].get<bool>(), c["live"].is_object() ? &st : nullptr);
    check("agy turnOf #" + std::to_string(i++), got == s(c["out"]), got + " want " + s(c["out"]));
  }
  i = 0;
  for (const json& c : f["launchDirs"]) {
    std::vector<std::string> dirs; for (const json& d : c["addDirs"]) dirs.push_back(s(d));
    const agy::Launch l = agy::launch("agy", "16979623-5684-41e8-9711-9f2d9ea8cc36", EnvList(), json::object(), true, "t", dirs);
    check("agy launch --add-dir #" + std::to_string(i++), json(l.args) == c["args"], json(l.args).dump());
  }
  // ---- a Gemini tile's own model: the list, cleanModel / storedModel / modelName, planModel, the launch
  check("agy models: the list is lib/agy.js MODELS", [&] { const auto& m = agy::models(); if (m.size() != f["models"].size()) return false;
    for (size_t k = 0; k < m.size(); k++) if (s(f["models"][k]["id"]) != m[k].id || s(f["models"][k]["name"]) != m[k].name) return false; return true; }());
  i = 0;
  for (const json& c : f["cleanModel"]) {
    std::string m; const int k = agy::cleanModel(c["v"], m);
    const json got = k == 0 ? json("undefined") : k == 1 ? json() : json(m);
    check("agy cleanModel #" + std::to_string(i), got == c["out"], got.dump() + " for " + c["v"].dump());
    check("agy storedModel / modelName #" + std::to_string(i), json(agy::storedModel(c["v"]).empty() ? json() : json(agy::storedModel(c["v"]))) == c["stored"]
      && (c["name"].is_null() ? agy::storedModel(c["v"]).empty() : agy::modelName(agy::storedModel(c["v"])) == s(c["name"])), c["v"].dump());
    i++;
  }
  i = 0;
  for (const json& c : f["planModel"]) { const json got = agy::planModel(s(c["cur"]), c["change"]); check("agy planModel #" + std::to_string(i++), got == c["out"], got.dump() + " want " + c["out"].dump()); }
  i = 0;
  for (const json& c : f["launchModel"]) {
    const agy::Launch l = agy::launch("agy", "16979623-5684-41e8-9711-9f2d9ea8cc36", EnvList(), json::object(), true, "t", { "C:\\ud\\auditors\\t1" }, s(c["model"]));
    check("agy launch --model #" + std::to_string(i++), json(l.args) == c["args"], json(l.args).dump());
  }
  if (!deck::edition::kPublic) check("auditor prompt: the Gemini auditor's wording is lib/auditors.js's", auditorPrompt("", "auditor 1", "C:\\ud\\auditors\\t1", "\\", "agy") == s(f["auditorPromptAgy"]),
    auditorPrompt("", "auditor 1", "C:\\ud\\auditors\\t1", "\\", "agy"));
  // ---- Gemini accounts (other agy installs): against lib/agy.js, then the copy over MemFiles
  i = 0;
  for (const json& c : f["accounts"]) {
    const json st = { { "label", "gm" }, { "accounts", c["in"] } };
    const json got = agy::settingsOf(st)["accounts"];
    check("agy accountsOf #" + std::to_string(i) + " " + cut(c["in"]), got == c["settings"], got.dump());
    check("agy accountsView #" + std::to_string(i), agy::accountsView(st) == c["view"], agy::accountsView(st).dump());
    for (const json& o : c["of"]) { const std::string id = o["id"].is_string() ? o["id"].get<std::string>() : std::string(); const json a = agy::accountOf(st, id);
      check("agy accountOf #" + std::to_string(i) + " " + o["id"].dump(), a == o["out"], a.dump()); }
    check("agy standardOf #" + std::to_string(i), agy::standardOf(st) == c["standard"], agy::standardOf(st).dump());
    check("agy onlyAccount #" + std::to_string(i), agy::onlyAccount(st) == c["only"], agy::onlyAccount(st).dump());
    i++;
  }
  for (const json& c : f["idFrom"]) { const std::string in = c["in"].is_string() ? c["in"].get<std::string>() : c["in"].is_null() ? std::string() : c["in"].dump();
    check("agy idFrom " + c["in"].dump(), agy::idFrom(in) == s(c["out"]), agy::idFrom(in)); }
  i = 0;
  for (const json& c : f["listAll"]) {
    const json got = agy::listAll(c["in"]);
    check("agy listAll #" + std::to_string(i), got == c["out"], got.dump());
    const json again = agy::listAll(got["agy"]);
    check("agy listAll #" + std::to_string(i++) + " again: nothing added", again == c["again"] && again["added"].is_null(), again.dump());
  }
  i = 0;
  for (const json& c : f["mergeSaved"]) { const json got = agy::mergeSaved(c["cur"], c["inc"]); check("agy mergeSaved #" + std::to_string(i++), got == c["out"], got.dump() + "  want " + c["out"].dump()); }
  i = 0;
  for (const json& c : f["accountDirs"]) {
    fake::Env e; e.env.clear(); for (auto it = c["env"].begin(); it != c["env"].end(); ++it) e.env.emplace_back(it.key(), it.value().get<std::string>());
    const agy::Dirs d = agy::accountDirs(c["acct"], e, s(c["home"]));
    check("agy accountDirs #" + std::to_string(i++), d.conversations == s(c["out"]["conversations"]) && d.status == s(c["out"]["status"]), d.conversations + " | " + d.status);
  }
  i = 0;
  for (const json& c : f["accountEnv"]) {
    EnvList env; for (const json& kv : c["env"]) env.emplace_back(s(kv[0]), s(kv[1]));
    json got = json::array(); for (const auto& kv : agy::accountEnv(env, c["acct"], c["isWin"].get<bool>())) got.push_back({ kv.first, kv.second });
    check("agy accountEnv #" + std::to_string(i++) + " " + cut(c["acct"]) + (c["isWin"].get<bool>() ? " win" : " posix"), got == c["out"], got.dump() + "  want " + c["out"].dump());
  }
  { fake::MemFiles m;
    const std::string A = "C:\\a\\.gemini\\antigravity-cli", B = "C:\\b\\.gemini\\antigravity-cli", id = "0f1e2d3c-4b5a-4968-8776-655443322110";
    m.write(A + "\\conversations\\" + id + ".db", "DB"); m.write(A + "\\conversations\\" + id + ".db-wal", "WAL");
    m.write(A + "\\brain\\" + id + "\\.system_generated\\logs\\transcript.jsonl", "{}\n");
    check("agy conversationFiles: the .db and the -wal that are there", agy::conversationFiles(A + "\\conversations", id, m) == std::vector<std::string>{ id + ".db", id + ".db-wal" });
    check("agy conversationFiles: not a conversation id -> none", agy::conversationFiles(A + "\\conversations", "..\\x", m).empty());
    json r = agy::copyConversation(A + "\\conversations", B + "\\conversations", id, 1, m);
    std::string got;
    check("agy copyConversation: the files and the brain folder, nothing set aside in an empty install",
      r == json({ { "copied", { id + ".db", id + ".db-wal", "brain/" + id } }, { "setAside", json::array() } }) && m.read(B + "\\conversations\\" + id + ".db", got) && got == "DB"
      && m.isFile(B + "\\brain\\" + id + "\\.system_generated\\logs\\transcript.jsonl"), r.dump());
    m.write(A + "\\conversations\\" + id + ".db", "DB2");
    r = agy::copyConversation(A + "\\conversations", B + "\\conversations", id, 2, m);
    std::string aside, now2;
    check("agy copyConversation: what the target had is set aside (renamed or copied aside), never lost",
      r["setAside"] == json({ id + ".db", id + ".db-wal", id }) && m.read(B + "\\conversations\\" + id + ".db.before-move-2", aside) && aside == "DB"
      && m.read(B + "\\conversations\\" + id + ".db", now2) && now2 == "DB2" && m.isFile(B + "\\brain\\" + id + ".before-move-2\\.system_generated\\logs\\transcript.jsonl"), r.dump());
    std::string threw;
    try { agy::copyConversation(B + "\\nothing", A + "\\conversations", id, 3, m); } catch (const std::exception& e) { threw = e.what(); }
    std::string still;
    check("agy copyConversation: no .db in the source -> refused, nothing touched", threw.find("is not in") != std::string::npos && m.read(A + "\\conversations\\" + id + ".db", still) && still == "DB2", threw); }
}
