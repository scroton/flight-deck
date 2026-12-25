// core/deck/deck_models.cpp - THIS deck's Claude models on Deck::Impl (tilemodel.hpp buildModels says what the list is
// made of). 2026-12-24: "is there a way to make the deck pull in new ones next time?" - "Both and can this be something
// users can modify maybe?" (both = a published list and learning from sessions).
//   <state>/models.json   { v, published: [ids], learned: [ids] }: what the shell last fetched, what the sessions taught
//   settings.claudeModels the person's own rows, as typed (Settings, Tiles)
//   meta.models           the list, for the Model menus (the Windows shell, the Mac, the phone page)
// Only ids of the shape claude-<family>-<n>-<n> are kept from the published list and from sessions; the deck names them.
#include "deck_impl.hpp"

namespace deck { namespace core {

using D = Deck::Impl;

static const char* const kModelsFile = "models.json";
static const size_t kModelsKept = 40;

void D::initModels() {
  std::string text;
  if (sm.files->read(joinPath(stateDir, kModelsFile), text)) {
    const json j = json::parse(text, nullptr, false);
    if (js::get(j, "published").is_array()) modelsPublished = j["published"];
    if (js::get(j, "learned").is_array()) modelsLearned = j["learned"];
  }
  rebuildModels(false);
}

void D::saveModels() {
  if (!sm.files->writeAtomic(joinPath(stateDir, kModelsFile), json{ { "v", 1 }, { "published", modelsPublished }, { "learned", modelsLearned } }.dump(1))) logEvent("models", "save failed");
}

void D::rebuildModels(bool push) {
  ModelList next = buildModels(modelsPublished, modelsLearned, js::get(settings, "claudeModels"));
  const bool changed = modelsJson(next) != modelsJson(models);
  models = std::move(next);
  if (push && changed && started) pushMeta();
}

// A Claude tile's session answered with a model NEWER than this build's own rows of its family (or of a family the build
// does not know) that no session of this deck ran before: it is LEARNED. An older one is not: the menu grows with new
// models, not with the old ones a resumed session still names. One the deck had no row for (newer than this build knows, not on the published list yet) gets a row,
// named by the deck from its id; one that was only on the published list is proven now, so its family's word can mean it
// (tilemodel.hpp buildModels). Looked at with every tick of the tile.
void D::learnModel(const Tile& t) {
  if (t.s.kind != "claude" || !t.tail) return;
  const std::optional<std::string>& m = t.tail->facts().lastModel;
  if (!m || m->empty()) return;
  const std::string id = lowerAscii(*m);
  ModelIdParts p;
  if (!parseModelId(id, &p)) return;
  for (const ModelChoice& b : tileModels()) { ModelIdParts q; if (parseModelId(b.id, &q) && q.family == p.family && (q.major > p.major || (q.major == p.major && q.minor >= p.minor))) return; }
  for (const json& l : modelsLearned) if (l == json(id)) return;
  if (modelsLearned.size() >= kModelsKept) return;
  bool had = false; for (const ModelRow& r : models) if (r.id == id) had = true;
  modelsLearned.push_back(id);
  saveModels();
  rebuildModels(true);
  logEvent("models", id8(t.s.id) + ": its session runs " + id + (had ? ", a row this deck had not seen run before: its family's word can mean it now"
    : ", which this deck had no row for: \"" + derivedModelName(id) + "\" is in the Model menu now"));
}

// The edition's published list, as the shell fetched it with its update check: [ids]. Kept whole (a list that shrank
// takes its rows away again); anything that is not such an id is not kept.
json D::setPublishedModels(const json& ids) {
  if (!ids.is_array()) return { { "ok", false }, { "error", "not a list" } };
  json clean = json::array();
  for (const json& v : ids) {
    if (!v.is_string() || clean.size() >= kModelsKept) continue;
    const std::string id = lowerAscii(js::trim(v.get<std::string>()));
    if (!parseModelId(id)) continue;
    bool have = false; for (const json& c : clean) if (c == json(id)) have = true;
    if (!have) clean.push_back(id);
  }
  if (clean == modelsPublished) return { { "ok", true }, { "changed", false }, { "count", (double)clean.size() } };
  std::string fresh;
  for (const json& c : clean) { const std::string id = c.get<std::string>(); bool known = false; for (const ModelRow& r : models) if (r.id == id) known = true; if (!known) fresh += (fresh.empty() ? "" : ", ") + derivedModelName(id); }
  modelsPublished = clean;
  saveModels();
  rebuildModels(true);
  logEvent("models", "the published list names " + std::to_string(clean.size()) + " model" + (clean.size() == 1 ? "" : "s") + (fresh.empty() ? ": no row is new" : ": new in the Model menu: " + fresh));
  return { { "ok", true }, { "changed", true }, { "count", (double)clean.size() } };
}

}}  // namespace deck::core
