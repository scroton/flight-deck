// core/deck/agybridge.cpp - see agybridge.hpp. The status object is the owner's ~/gemini/setup/agy-statusline.js, line
// for line (its STATE table, its quota filter, its rounding).
#include "agybridge.hpp"
#include "agy.hpp"
#include "util.hpp"
#include <cmath>

namespace deck { namespace core { namespace agy {

// JS Number(v) || 0 for what a payload may carry there
static double numberOr0(const json& v) {
  if (v.is_number()) { const double d = v.get<double>(); return std::isfinite(d) ? d : 0; }
  if (v.is_string()) { const std::string s = v.get<std::string>(); char* end = nullptr; const double d = std::strtod(s.c_str(), &end); return end && *end == 0 && !s.empty() && std::isfinite(d) ? d : 0; }
  if (v.is_boolean()) return v.get<bool>() ? 1 : 0;
  return 0;
}
static const json& at(const json& o, const char* k) { static const json none; return o.is_object() && o.contains(k) ? o[k] : none; }
static bool truthy(const json& v) {
  if (v.is_null()) return false;
  if (v.is_boolean()) return v.get<bool>();
  if (v.is_number()) return v.get<double>() != 0;
  if (v.is_string()) return !v.get<std::string>().empty();
  return true;
}

json bridgeStatus(const json& d, const std::string& tileId, const std::string& nowIso) {
  const json& as = at(d, "agent_state");
  const json agentState = truthy(as) ? as : json();
  const json& c1 = at(d, "conversation_id"); const json& c2 = at(d, "session_id");
  const json conv = truthy(c1) ? c1 : truthy(c2) ? c2 : json();
  const double pct = std::max(0.0, std::min(100.0, numberOr0(at(at(d, "context_window"), "used_percentage"))));
  // ...and in tokens, where agy says how large its window is (0.9.11: the note "think about compacting" is set in tokens)
  const double window = numberOr0(at(at(d, "context_window"), "context_window_size"));
  json quota = json::object();
  const json& q = at(d, "quota");
  if (q.is_object()) for (auto it = q.begin(); it != q.end(); ++it) {
    const json& b = it.value();
    if (!truthy(b)) continue;
    const json& rt = at(b, "reset_time");
    const std::string rts = rt.is_string() ? rt.get<std::string>() : rt.is_null() ? std::string() : rt.dump();
    if (rts.compare(0, 4, "1970") == 0) continue;                       // buckets this account never touched
    json one = json::object();                                          // (JSON.stringify leaves an undefined value out)
    if (b.is_object() && b.contains("remaining_fraction")) one["remaining"] = b["remaining_fraction"];
    if (b.is_object() && b.contains("reset_in_seconds")) one["resetInSec"] = b["reset_in_seconds"];
    quota[it.key()] = one;
  }
  std::string state;
  const std::string a = agentState.is_string() ? agentState.get<std::string>() : std::string();
  if (a == "idle") state = "idle"; else if (a == "working" || a == "tool_use") state = "busy"; else if (a == "authenticating") state = "starting";
  else state = truthy(agentState) ? "busy" : "starting";
  const json& m = at(d, "model");
  json out = { { "v", 1 }, { "conversationId", conv }, { "tile", tileId.empty() ? json() : json(tileId) }, { "state", state }, { "agentState", agentState },
    { "model", truthy(at(m, "id")) ? at(m, "id") : json() }, { "effort", truthy(at(m, "effort")) ? at(m, "effort") : json() },
    { "contextPct", std::round(pct * 10) / 10 }, { "quota", quota }, { "at", nowIso } };
  if (window > 0) out["contextTokens"] = std::round(pct * window / 100);
  return out;
}

static std::string join(const std::string& dir, const std::string& name, char sep) { return dir.empty() ? name : (dir.back() == '\\' || dir.back() == '/') ? dir + name : dir + sep + name; }
std::string bridgeTileFile(const std::string& dir, const std::string& tileId, char sep) {
  if (tileId.empty() || dir.empty()) return std::string();
  std::string t = tileId;
  for (char& ch : t) if (!((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '.' || ch == '-')) ch = '_';
  return join(dir, "tile-" + t + ".json", sep);
}
std::string bridgeFile(const std::string& dir, const json& status, char sep) {
  if (dir.empty()) return std::string();
  const json& c = at(status, "conversationId");
  // (a conversation id names a file in that folder only when it is one: never a path out of it)
  if (c.is_string() && isConversationId(c.get<std::string>())) return join(dir, c.get<std::string>() + ".json", sep);
  const json& t = at(status, "tile");
  return t.is_string() ? bridgeTileFile(dir, t.get<std::string>(), sep) : std::string();
}

std::vector<std::string> splitCommand(const std::string& cmd) {
  std::vector<std::string> out; std::string cur;
  for (char ch : cmd) { if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') { if (!cur.empty()) out.push_back(cur); cur.clear(); } else cur += ch; }
  if (!cur.empty()) out.push_back(cur);
  return out;
}

std::string personalStatusCommand(const json& sl) {
  if (!sl.is_object()) return std::string();
  if (sl.contains("enabled") && sl["enabled"] == json(false)) return std::string();
  if (sl.contains("type") && sl["type"].is_string() && sl["type"] != "command") return std::string();
  const json& c = at(sl, "command");
  if (!c.is_string()) return std::string();
  const std::vector<std::string> parts = splitCommand(c.get<std::string>());
  if (parts.empty()) return std::string();
  for (const std::string& p : parts) if (p == kStatusArg) return std::string();   // the deck's own status mode: never run twice
  std::string out; for (const std::string& p : parts) { if (!out.empty()) out += ' '; out += p; }
  return out;
}

json bridgeSetting(const std::string& command, const json& personal) {
  json s = personal.is_object() ? personal : json::object();
  s["enabled"] = true; s["type"] = "command"; s["command"] = command;
  if (!(s.contains("stack_with_default") && s["stack_with_default"].is_boolean())) s["stack_with_default"] = true;
  return s;
}

void withBridge(std::vector<std::string>& args, const json& setting) {
  for (size_t i = 0; i + 1 < args.size(); i++) if (args[i] == "--settings") {
    json o = json::parse(args[i + 1], nullptr, false);
    if (o.is_object()) { o["statusLine"] = setting; args[i + 1] = o.dump(); return; }
  }
  args.push_back("--settings"); args.push_back(json{ { "statusLine", setting } }.dump());
}

}}}  // namespace deck::core::agy
