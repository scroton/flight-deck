// core/deck/runpage.cpp — see runpage.hpp.
#include "runpage.hpp"
#include "hash.hpp"
#include "util.hpp"
#include "../session/jsutil.hpp"

#include <cstdio>

namespace deck { namespace core { namespace runpage {

namespace js = deck::session::js;

namespace {
// one character of UTF-8, strictly; false = not UTF-8
bool next(const std::string& s, size_t& i, uint32_t& cp) {
  const unsigned char c = (unsigned char)s[i];
  const size_t n = c < 0x80 ? 1 : c >= 0xC2 && c < 0xE0 ? 2 : c >= 0xE0 && c < 0xF0 ? 3 : c >= 0xF0 && c < 0xF5 ? 4 : 0;
  if (!n || i + n > s.size()) return false;
  cp = n == 1 ? c : n == 2 ? c & 0x1F : n == 3 ? c & 0x0F : c & 0x07;
  for (size_t k = 1; k < n; k++) { const unsigned char d = (unsigned char)s[i + k]; if ((d & 0xC0) != 0x80) return false; cp = (cp << 6) | (d & 0x3F); }
  if ((n == 3 && cp < 0x800) || (n == 4 && (cp < 0x10000 || cp > 0x10FFFF)) || (cp >= 0xD800 && cp < 0xE000)) return false;
  i += n;
  return true;
}
// a character that is not seen, or makes others be seen in another place: no command may hold one
bool misleads(uint32_t c) {
  if (c < 0x20) return c != '\n' && c != '\t';
  return c == 0x7F || (c >= 0x80 && c < 0xA1) || c == 0xAD || c == 0x034F || c == 0x061C || c == 0x115F || c == 0x1160 || c == 0x1680
    || c == 0x17B4 || c == 0x17B5 || (c >= 0x180B && c <= 0x180F) || (c >= 0x2000 && c <= 0x200F) || (c >= 0x2028 && c <= 0x202F)
    || (c >= 0x205F && c <= 0x206F) || c == 0x2800 || c == 0x3000 || c == 0x3164 || (c >= 0xFE00 && c <= 0xFE0F) || c == 0xFEFF || c == 0xFFA0
    || (c >= 0xFFF0 && c <= 0xFFFD) || (c >= 0xE000 && c <= 0xF8FF) || c == 0x110BD || c == 0x110CD || (c >= 0x13430 && c <= 0x1345F)
    || (c >= 0x1BCA0 && c <= 0x1BCA3) || (c >= 0x1D173 && c <= 0x1D17A) || c >= 0xE0000;
}
// a letter written from right to left: it turns what stands beside it round too, so C:\a\<one>\<two> is drawn with its folders swapped
bool turnsRound(uint32_t c) {
  return (c >= 0x0590 && c <= 0x08FF) || (c >= 0xFB1D && c <= 0xFDFF) || (c >= 0xFE70 && c <= 0xFEFE) || (c >= 0x10800 && c <= 0x10FFF) || (c >= 0x1E800 && c <= 0x1EFFF);
}
size_t chars(const std::string& s) { size_t n = 0; for (unsigned char c : s) if ((c & 0xC0) != 0x80) n++; return n; }
std::string under(const std::string& dir, const std::string& name) {
  const char sep = dir.find('\\') != std::string::npos && dir.find('/') == std::string::npos ? '\\' : '/';
  return dir + sep + name;
}
std::string word(const json& v, size_t max) {
  std::string s = v.is_string() ? plainWords(js::trim(v.get<std::string>())) : v.is_number() ? js::numberText(v.get<double>()) : std::string();
  if (s.size() > max) { size_t n = max; while (n > 0 && ((unsigned char)s[n] & 0xC0) == 0x80) n--; s.resize(n); }
  return s;
}
// a PowerShell string in single quotes: PowerShell takes four curly quotes for the straight one, so each is doubled
std::string quoted(const std::string& s) {
  std::string o = "'";
  for (size_t i = 0; i < s.size(); i++) {
    if (s[i] == '\'') { o += "''"; continue; }
    if (i + 2 < s.size() && (unsigned char)s[i] == 0xE2 && (unsigned char)s[i + 1] == 0x80 && (unsigned char)s[i + 2] >= 0x98 && (unsigned char)s[i + 2] <= 0x9B) {
      o += s.substr(i, 3); o += s.substr(i, 3); i += 2; continue;
    }
    o += s[i];
  }
  return o + "'";
}

// the clean-up tool's page file: { session, claude_pid, rows: [{ item: { kind }, what, size, commands, safe, rule }] }
void readTool(Files& files, const LaunchPage& p, bool win, Shown& out) {
  out.tool = true;
  if (!win) { out.problem = "the clean-up tool is for Windows"; return; }
  const std::string want = "page-" + p.sha + ".json";
  if (p.sha.size() != 16 || baseName(p.file) != want) { out.problem = "the record does not name a page file of the clean-up tool"; return; }
  const FileStat st = files.stat(p.file);
  std::string body;
  if (!st.exists || st.isDir || st.size > kToolFileMax || !files.read(p.file, body)) { out.problem = "its file is not there any more, or cannot be read: " + p.file; return; }
  if (hexOf(sha256(body)).substr(0, 16) != p.sha) { out.problem = "its file changed after the page was made: these are not the commands the session showed. Nothing will be run from this page"; return; }
  const json j = parseState(body);
  const json& rows = js::get(j, "rows");
  if (!rows.is_array() || rows.empty()) { out.problem = "its file lists nothing"; return; }
  bool checked = true; size_t n = 0;
  for (const json& r : rows) {
    Row x; x.dir = std::to_string(++n);
    x.what = word(js::get(r, "what"), 600);
    const std::string size = word(js::get(r, "size"), 80), rule = word(js::get(r, "rule"), 600);
    x.does = size + (rule.empty() ? std::string() : (size.empty() ? "" : " \xC2\xB7 ") + std::string("what stops the session: ") + rule);
    x.checked = word(js::get(r, "safe"), 600);
    const json& item = js::get(r, "item");
    const std::string kind = js::str(js::get(item, "kind"));
    if (kind.empty() || kind == "command") checked = false;
    const json& cs = js::get(r, "commands");
    if (cs.is_array()) for (const json& c : cs) x.command += (x.command.empty() ? "" : "\n") + js::str(c);
    out.rows.push_back(std::move(x));
  }
  if (checked) out.look = "cleanup";
}
void readAny(Files& files, const LaunchPage& p, Shown& out) {
  out.problem = p.bad;
  for (const LaunchRow& r : p.rows) {
    Row x; x.dir = r.dir; x.what = plainWords(r.tile); x.does = plainWords(r.does);
    x.changes = plainWords(r.changes); x.undo = plainWords(r.undo); x.checked = plainWords(r.checked);
    const std::string f = under(under(p.run, r.dir), "COMMAND.txt");
    const FileStat st = files.stat(f);
    std::string text;
    if (!st.exists || st.isDir) { if (out.problem.empty()) out.problem = "there is no command at " + f; }
    else if (st.size > 64 * 1024 || !files.read(f, text)) { if (out.problem.empty()) out.problem = "the command at " + f + " cannot be read"; }
    if (text.compare(0, 3, "\xEF\xBB\xBF") == 0) text.erase(0, 3);
    for (char c : text) if (c != '\r') x.command += c;
    while (!x.command.empty() && (x.command.back() == '\n' || x.command.back() == ' ' || x.command.back() == '\t')) x.command.pop_back();
    if (out.problem.empty() && (x.changes.empty() || x.undo.empty() || x.checked.empty()))
      out.problem = "row " + x.dir + " does not say what it changes, whether it can be undone and what the session checked";
    out.rows.push_back(std::move(x));
  }
}
}  // namespace

std::string commandProblem(const std::string& command) {
  if (js::trim(command).empty()) return "it is empty";
  if (chars(command) > kCommandMax) return "it is over " + std::to_string(kCommandMax) + " characters, too long to read before it runs";
  int blanks = 0, lines = 0;
  for (size_t i = 0; i < command.size();) {
    uint32_t c = 0;
    if (!next(command, i, c)) return "it holds bytes that are not text";
    if (misleads(c)) { char b[16]; std::snprintf(b, sizeof b, "U+%04X", (unsigned)c); return std::string("it holds a character that cannot be seen (") + b + ")"; }
    if (turnsRound(c)) return "it holds letters written from right to left, which are not drawn in the order the shell reads them in";
    if (c == '\n') { if (++lines > 3) return "it has more than two empty lines in a row, which could hide the lines below"; blanks = 0; }
    else if (c == ' ' || c == '\t') { if (++blanks > 40) return "it has a long run of blanks, which could hide what follows"; }
    else { blanks = 0; lines = 0; }
  }
  return std::string();
}
std::string plainWords(const std::string& s) {
  std::string o;
  for (size_t i = 0; i < s.size();) {
    const size_t at = i; uint32_t c = 0;
    if (!next(s, i, c)) { o += "\xEF\xBF\xBD"; i = at + 1; continue; }
    if (c == 0xFE0F || c == 0x200D) continue;            // (part of an emoji: nothing is lost without it)
    if (misleads(c)) o += c == '\r' ? "" : c == 0xA0 ? " " : "\xEF\xBF\xBD"; else o.append(s, at, i - at);
  }
  return o;
}

Shown read(Files& files, const LaunchPage& p, bool win) {
  Shown out;
  if (p.tool) readTool(files, p, win, out); else readAny(files, p, out);
  size_t total = 0;
  for (const Row& r : out.rows) {
    total += chars(r.command);
    if (!out.problem.empty()) continue;
    const std::string bad = commandProblem(r.command);
    if (!bad.empty()) out.problem = "the command of row " + r.dir + " is refused: " + bad;
  }
  // (the tool runs its rows from its own file, one by one: there the length of a command line is no matter)
  if (out.problem.empty() && !p.tool && out.rows.size() > kRowsMax) out.problem = "it has " + std::to_string(out.rows.size()) + " commands: more than " + std::to_string(kRowsMax) + " on one page are not run";
  if (out.problem.empty() && !p.tool && total > kTotalMax) out.problem = "its commands are over " + std::to_string(kTotalMax) + " characters together, too much to read before they run";
  if (!out.problem.empty()) out.look = "any";
  json all = { p.title, p.note, p.why, p.cwd, p.by, p.bySession, p.close, out.look, out.tool, p.file };
  for (const Row& r : out.rows) all.push_back({ r.dir, r.what, r.does, r.changes, r.undo, r.checked, r.command });
  out.sha = hexOf(sha256(all.dump(-1, ' ', false, json::error_handler_t::replace)));
  return out;
}

Launch launch(const std::vector<Row>& rows, const std::string& cwd, bool win) {
  Launch l; const std::string n = std::to_string(rows.size());
  if (!win) {
    l.file = "/bin/zsh";
    // each row in a shell of its own that stops at its first failure; `zsh -n` reads every row before one runs. A row is done
    // when its shell got past its last line (kLastLine): one that left early (exit, break, return) ends with another number
    const std::string driver =
      "cwd=$1; shift; n=$(( $# / 2 )); i=0\n"
      "for a in {1..$n}; do c=${@[2*a]}; print -r -- \"$c\" | /bin/zsh -f -n /dev/stdin || { print -r -- \"Row $a cannot be read by the shell. Nothing was run.\"; exit " + std::to_string(kNotReadable) + "; }; done\n"
      "for a in {1..$n}; do t=${@[2*a-1]}; c=${@[2*a]}; print; print -r -- \"$a of $n: $t\"; print -r -- \"$c\"; print\n"
      "( cd -- \"$cwd\" || exit 1; set -e; eval \"$c\"; exit " + std::to_string(kLastLine) + " ); r=$?\n"
      "if [ $r -ne " + std::to_string(kLastLine) + " ]; then [ $r -ne 0 ] || r='it stopped before its last line'; print; print -r -- \"Row $a failed ($r). The rows after it were not run.\"; exit $(( " + std::to_string(kRowFailed) + " + a )); fi; done\n"
      "print; print -r -- \"$n of $n done.\"; exit " + std::to_string(kDone);
    l.args = { "-l", "-c", driver, "deck-run", cwd };
    for (const Row& r : rows) { l.args.push_back(r.what); l.args.push_back(r.command); }
    return l;
  }
  l.file = "powershell.exe";
  // Each row in a PowerShell of its own (nothing it sets reaches the next one), statement by statement: a program that ends with
  // a number other than 0 stops the row there, as it does in zsh. The row is done when its shell got past the last statement: it
  // then ends with a number made up for this run, and a row that left early (exit, break, continue, return) with another one.
  // All rows are read before the first runs; what the reader would leave out (trap, param, using, blocks, #requires) is refused.
  std::string s = "[Console]::OutputEncoding=[Text.Encoding]::UTF8;$deckRows=@(";
  for (size_t i = 0; i < rows.size(); i++) s += (i ? "," : "") + std::string("@{t=") + quoted(rows[i].what) + ";c=" + quoted(rows[i].command) + "}";
  s += ");$deckCwd=" + quoted(cwd) + ";\n"
    "$last=Get-Random -Minimum 1000 -Maximum 2000000000;"
    "$head='$ErrorActionPreference=''Stop'';[Console]::OutputEncoding=[Text.Encoding]::UTF8;function deck-check{if($global:LASTEXITCODE){Write-Host \"It ended with $global:LASTEXITCODE.\" -ForegroundColor Red;exit 1}};"
    "$global:LASTEXITCODE=0;Set-Location -LiteralPath '''+[Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($deckCwd)+''''+\"`n\";\n"
    "$n=0;foreach($r in $deckRows){$n++;$e=$null;$k=$null;$why=$null;$a=[Management.Automation.Language.Parser]::ParseInput($r.c,[ref]$k,[ref]$e);$b=$a.EndBlock;"
    "if($e.Count){$why=$e[0].Message}elseif($a.ParamBlock -or $a.BeginBlock -or $a.ProcessBlock -or $a.DynamicParamBlock -or $a.UsingStatements.Count -or $a.ScriptRequirements -or -not $b -or -not $b.Unnamed -or $b.Traps.Count)"
    "{$why='trap, param, using, #requires and blocks are not taken here.'}elseif(-not $b.Statements.Count){$why='it holds no command.'}"
    "else{$r.x=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($head+(@($b.Statements|ForEach-Object{$_.Extent.Text+\"`ndeck-check\"}) -join \"`n\")+\"`nexit $last\"));if($r.x.Length -gt 32000){$why='it is too long.'}}"
    "if($why){Write-Host \"Row $n cannot be read by PowerShell: $why Nothing was run.\" -ForegroundColor Red;exit " + std::to_string(kNotReadable) + "}}\n"
    "$n=0;foreach($r in $deckRows){$n++;Write-Host '';Write-Host \"$n of " + n + ": $($r.t)\" -ForegroundColor Cyan;Write-Host $r.c -ForegroundColor DarkGray;Write-Host '';"
    "$global:LASTEXITCODE=0;& \"$PSHOME\\powershell.exe\" -NoLogo -NoProfile -OutputFormat Text -EncodedCommand $r.x;"
    "if($global:LASTEXITCODE -ne $last){Write-Host '';Write-Host \"Row $n failed: it stopped before its last line was done.\" -ForegroundColor Red;Write-Host 'The rows after it were not run.';exit (" + std::to_string(kRowFailed) + "+$n)}}\n"
    "Write-Host '';Write-Host '" + n + " of " + n + " done.' -ForegroundColor Green;exit " + std::to_string(kDone);
  l.args = { "-NoLogo", "-NoProfile", "-Command", s };
  return l;
}
Launch toolLaunch(const std::string& python, const std::string& script, const LaunchPage& p) {
  return Launch{ python, { "-I", script, "run", p.file, "--sha", p.sha } };
}

End ended(int code, size_t rows, bool tool) {
  End e; const std::string n = std::to_string(rows);
  if (tool) { e.ok = code == 0; e.text = e.ok ? n + " of " + n + " done" : "not all of it was done: its tile says which"; e.word = e.ok ? "done" : "not all done"; return e; }
  e.word = "ended before the last row";
  if (code == kDone) { e.ok = true; e.text = n + " of " + n + " done"; e.word = "done"; }
  else if (code == kNotReadable) { e.text = "nothing was run: a command cannot be read by the shell. Its tile says which"; e.word = "nothing was run"; }
  else if (code > kRowFailed && code <= kRowFailed + (int)rows) { const int k = code - kRowFailed; e.text = "row " + std::to_string(k) + " of " + n + " failed" + (k < (int)rows ? ", the rows after it were not run" : "") + ": see its tile"; e.word = "row " + std::to_string(k) + " failed"; }
  else e.text = "it ended before the last row was done (" + std::to_string(code) + "): see its tile";
  return e;
}

}}}  // namespace deck::core::runpage
