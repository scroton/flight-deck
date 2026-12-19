// core/deck/agentlists.hpp - Past and Elsewhere for the sessions that are not Claude Code's: Gemini (agy), Codex and Grok.
// 2026-12-16 (ask r39): "Past for Codex and Gemini in the next release"; 2026-12-17: "work on the elsewhere + past".
//
// WHAT IS ON DISK (seen on agy 1.5.x and Codex 0.178):
//   agy     <home>/conversations/<id>.db; cache/conversation_metadata.json lists every one with its title, first prompt, folder
//           and `is_internal` (a subagent's: never listed); presence/<id>.lock is HELD OPEN by the agy that has it open
//   codex   sessions/Y/M/D/rollout-<time>-<id>.jsonl (session_meta: cwd, source - a word for a person's, an object for a
//           subagent's); session_index.jsonl has the names; thread-writer-locks/<id>.lock is HELD OPEN by the codex that writes it
//   grok    sessions/<cwd, percent-encoded>/<id>/summary.json (title, cwd, session_kind / hidden: a subagent's is never
//           listed); active_sessions.json lists the sessions a running grok has open, WITH its pid (2026-12-17, from
//           Grok's source: cg/xai-grok-active-sessions/src/lib.rs; no real Grok seen)
// agy and codex write no pid anywhere, and their lock files outlive their programs. So "is it running, and where" is asked
// of the system: which process has that lock file open (ProcessList::holders). No lock is taken, nothing is opened.
// Grok writes its pid: an entry counts while that pid is a running grok that this deck did not start.
//
// These run on the shell's Worker (deck_more.cpp) and touch Files and ProcessList only, and what they are handed.
#pragma once
#include "seams.hpp"
#include <set>
#include <string>
#include <vector>

namespace deck { namespace core { namespace agentlists {

struct Source {
  std::string kind;                  // "agy" | "codex" | "grok"
  std::string account, label;        // agy: the Gemini account's id and label; codex / grok: "codex" / "grok" and Settings' label
  std::string dir;                   // agy: its conversations folder; codex, grok: its sessions folder
  std::string statusDir;             // agy: where its status line writes
  std::string index;                 // codex: session_index.jsonl; grok: active_sessions.json
};
struct Live { const Source* source = nullptr; std::string id; uint32_t pid = 0; };

// The sessions some process holds open right now. `ours`: the processes this deck started; one of theirs, or of their
// children, is not listed. Costs one process snapshot when no agy / codex runs outside the deck, which is the usual case.
std::vector<Live> live(Files& files, ProcessList& procs, const std::vector<Source>& sources, const std::set<uint32_t>& ours);
// Elsewhere's rows, in externalSessions' shape + `kind` (hosted: the ids this deck's tiles hold)
std::vector<json> elsewhere(Files& files, ProcessList& procs, const std::vector<Source>& sources, const std::set<uint32_t>& ours, const std::set<std::string>& hosted, double now);
// Past's rows, in pastSessions' shape + `kind`: at most `limit` of each source, newest first
std::vector<json> past(Files& files, ProcessList& procs, const std::vector<Source>& sources, const std::set<uint32_t>& ours, const std::set<std::string>& hosted, size_t limit);

}}}  // namespace deck::core::agentlists
