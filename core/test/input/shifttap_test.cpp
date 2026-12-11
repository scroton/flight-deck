// core/test/input/shifttap_test.cpp — core/input/shifttap.hpp against the vectors of renderer/js/84-shifttap.js.
// shifttap-vectors.json is written by gen-shifttap.js (every release carries the answer the case wants, and the JS
// was checked against it when the file was written); this replays each case through the C++ copy.
#include "../../input/shifttap.hpp"
#include "../../third_party/nlohmann/json.hpp"
#include <fstream>
#include <sstream>
#include <cstdio>
#include <string>
using nlohmann::json;
using namespace deck;

static int pass = 0, fail = 0;
static void check(bool ok, const std::string& what) { if (ok) pass++; else { fail++; printf("FAIL %s\n", what.c_str()); } }

int main(int argc, char** argv) {
  std::ifstream in(argc > 1 ? argv[1] : "core/test/input/shifttap-vectors.json", std::ios::binary);
  std::stringstream ss; ss << in.rdbuf();
  json j = json::parse(ss.str(), nullptr, false);
  if (!j.is_object() || !j.contains("cases")) { printf("no shifttap-vectors.json\n"); return 2; }
  check(j.value("limit", 0) == (int)input::ShiftTap::LIMIT_MS, "the limit is the same number in both languages");
  check(j.value("settle", 0) == (int)input::ShiftTap::SETTLE_MS, "the quiet moment is the same number in both languages");
  for (const auto& c : j["cases"]) {
    input::ShiftTap tap;
    int i = 0;
    for (const auto& s : c["steps"]) {
      input::ShiftTapFlags f;
      f.repeat = s.value("repeat", false); f.mods = s.value("mods", false); f.both = s.value("both", false); f.mouse = s.value("mouse", false); f.blocked = s.value("blocked", false);
      const std::string op = s.value("op", std::string());
      const int64_t t = s.value("t", (int64_t)0);
      if (op == "down") tap.down(t, f);
      else if (op == "cancel") tap.cancel();
      else if (op == "up") {
        const bool got = tap.up(t, f);
        check(got == s.value("want", false), c.value("name", std::string()) + ": step " + std::to_string(i) + " answered " + (got ? "a tap" : "no tap"));
      }
      i++;
    }
  }
  // the held time comes back for the log, and a limit of the caller's own is honoured
  { input::ShiftTap tap; int64_t held = 0; tap.down(100, {}); check(tap.up(190, {}, 50, &held) == false && held == 90, "a caller's limit; the held time"); }
  printf("shifttap: %d passed, %d failed\n", pass, fail);
  return fail ? 1 : 0;
}
