'use strict';
// THE PUBLIC EDITION'S COPY: no texts. (The owner's deck ships a Gemini tile prompts in Gemini's own words (2026-12-09: "pick up the gemini
// prompts"). Until now a Gemini tile got the Claude texts with six phrases swapped (lib/pause.js forGemini), and had no
// "Prepare for compaction" or "End session" at all. These 13 texts were written by a Gemini session reading the deck's
// prompts as the session that RECEIVES them (the brief: 2026-12-08-prompt-for-gemini-deck-prompts.md; its answer:
// its proposals file 2026-12-08-deck-prompts-for-gemini.md, taken verbatim). They name THIS owner's own
// lanes and folders, so the public edition ships this file with empty tables and falls back to the swapped wording.
//
// What the deck needs of them is unchanged: a PAUSE text starts with "PAUSE:", a RESUME text with "RESUME:"; the answer
// to a PAUSE has a line "PAUSED <name> - <file>", to a RESUME a line "RESUMED <name>" (or "not paused");
// {pauseFile} and {restartedAt} are filled in by the deck (lib/pause.js fill). The compaction and end-session texts
// are plain prompts (no slash command), so they work typed at once into a busy session as well as held for its next turn.
//
// It loads two ways, as lib/layout.js does: a classic script in the renderer (window.GeminiPrompts: 35-groups.js builds
// the two menus' prompts from it) and require() in main (lib/pause.js) and under node. The native core's copy is
// core/deck/gemini_prompts.hpp, WRITTEN from this file by tools/gen-gemini-prompts.js: change a text here, run that.
(function (root, factory) {
  const api = factory();
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.GeminiPrompts = api;
})(typeof self !== 'undefined' ? self : this, function () {
  // none here: a Gemini tile gets the Claude texts with their six phrases swapped (lib/pause.js forGemini), and has no
  // Prepare for compaction or End session of its own
  const PAUSE = {}, RESUME = {}, PREP = {}, END = '';
  const has = () => !!(PAUSE.deck && RESUME.deck);
  return { PAUSE, RESUME, PREP, END, has };
});
