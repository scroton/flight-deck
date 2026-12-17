// core/deck/agentmodel.cpp - see agentmodel.hpp.
#include "agentmodel.hpp"
#include "agy.hpp"
#include <cctype>

namespace deck { namespace core { namespace agentmodel {

const std::vector<std::string>& efforts(const std::string& kind) {
  static const std::vector<std::string> agy = { "none", "low", "medium", "high", "xhigh", "max" };
  static const std::vector<std::string> grok = { "none", "minimal", "low", "medium", "high", "xhigh", "max" };
  static const std::vector<std::string> none;
  return kind == "agy" ? agy : kind == "grok" ? grok : none;
}

int cleanName(const json& v, std::string& out) {
  out.clear();
  if (v.is_null()) return 1;
  if (!v.is_string()) return 0;
  std::string s = v.get<std::string>();
  const size_t a = s.find_first_not_of(" \t"), b = s.find_last_not_of(" \t");
  s = a == std::string::npos ? std::string() : s.substr(a, b - a + 1);
  if (s.empty() || s == "default" || s == "none" || s == "clear") return 1;
  if (s.size() > 120) return 0;
  for (char c : s) if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-' || c == ':' || c == '/' || c == '[' || c == ']' || c == '=' || c == ',')) return 0;
  if (s[0] == '-') return 0;                                  // never a flag
  out = s; return 2;
}
std::string storedName(const json& v) { std::string m; return cleanName(v, m) == 2 ? m : std::string(); }
static bool takes(const std::string& kind, const std::string& e) { for (const std::string& x : efforts(kind)) if (x == e) return true; return false; }
std::string storedEffort(const std::string& kind, const json& v) {
  if (!v.is_string()) return std::string();
  std::string e = v.get<std::string>(); for (char& c : e) c = (char)std::tolower((unsigned char)c);
  return takes(kind, e) ? e : std::string();
}

json plan(const std::string& kind, const std::string& curModel, const std::string& curEffort, const json& change) {
  const json c = change.is_object() ? change : json::object();
  std::string model = curModel, effort = curEffort;
  if (c.contains("default") && c["default"] == json(true)) { model.clear(); effort.clear(); }
  if (c.contains("model")) {
    if (kind == "agy") {
      const json p = agy::planModel(curModel, json{ { "model", c["model"] } });
      if (!p.value("ok", false)) return p;
      model = p["model"].is_string() ? p["model"].get<std::string>() : std::string();
    } else {
      std::string m; const int k = cleanName(c["model"], m);
      if (k == 0) return { { "ok", false }, { "error", "not a model name: " + c["model"].dump() + (kind == "grok" ? " (one of `grok models`, or default)" : " (as Codex takes it with -m, or default)") } };
      model = k == 2 ? m : std::string();
    }
  }
  if (c.contains("effort")) {
    const json& e = c["effort"];
    if (efforts(kind).empty()) return { { "ok", false }, { "error", "a Codex tile has no effort the deck can set (Codex takes it only through -c, which it calls deprecated)" } };
    if (e.is_null() || e == "default") effort.clear();
    else {
      const std::string s = storedEffort(kind, e);
      if (s.empty()) { std::string list; for (const std::string& x : efforts(kind)) { if (!list.empty()) list += ", "; list += x; } return { { "ok", false }, { "error", "not an effort " + std::string(kind == "agy" ? "agy" : "Grok") + " takes: " + e.dump() + " (" + list + ", or default)" } }; }
      effort = s;
    }
  }
  return { { "ok", true }, { "model", model.empty() ? json() : json(model) }, { "effort", effort.empty() ? json() : json(effort) }, { "changed", model != curModel || effort != curEffort } };
}

void apply(const std::string& kind, std::vector<std::string>& args, const std::string& model, const std::string& effort) {
  if (kind == "grok") {
    if (!model.empty()) {
      bool put = false;
      for (size_t i = 0; i + 1 < args.size(); i++) if (args[i] == "-m" || args[i] == "--model") { args[i + 1] = model; put = true; }
      if (!put) { args.push_back("-m"); args.push_back(model); }
    }
    if (!effort.empty()) { args.push_back("--reasoning-effort"); args.push_back(effort); }
  } else if (kind == "codex") {
    if (!model.empty()) { args.push_back("-m"); args.push_back(model); }
  } else if (kind == "agy") {
    if (!effort.empty()) { args.push_back("--effort"); args.push_back(effort); }
  }
}

}}}  // namespace deck::core::agentmodel
