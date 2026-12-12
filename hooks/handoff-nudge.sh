#!/usr/bin/env bash
# UserPromptSubmit: once the main session's context passes handoff.max_context tokens (ai/kit/config.json), add a
# note asking for a "Next session" prompt after the task; from handoff.fresh_after tokens further on, once that note
# was given, a note to open the reply by offering a fresh session or /compact. Never stops a plan; never blocks;
# repeats only every further 50k.
# PostToolUse on Bash|Read|Grep|Glob: every handoff.max_reads reads or searches since the last prompt, past
# handoff.reads_from tokens, a note to send the search to a subagent (skill ai-kit:delegate). max_reads 0: off.
# A Read with no range or a plain cat of a code file of handoff.big_read lines or more: a note to read a range, once
# per prompt in the main session and once per subagent. big_read 0: off.
# PreToolUse on Bash|Read|Grep|Glob, called with "guard": the main session's read or search is blocked (exit 2) once
# handoff.block_reads (default 12; 0 = off) are counted in this prompt, past handoff.reads_from tokens; it only reads
# the count the PostToolUse side keeps, so a parallel batch started below the limit passes whole. A visible line
# starting "Debugging with user:" (or ดีบักกับผู้ใช้:) since the last prompt lets reads pass for that prompt (marker
# $reads.debug). Gap: that line written in the same message as the call may not be in the transcript yet: the block
# message says to call again once. Subagents pass.
set -euo pipefail

command -v jq >/dev/null 2>&1 || exit 0
. "$(dirname "$0")/lib.sh"
kit_enabled || exit 0
input="$(cat)"
transcript="$(jq -r '.transcript_path // empty' <<<"$input")"
session="$(jq -r '.session_id // empty' <<<"$input")"
[[ -n "$transcript" && -f "$transcript" && -n "$session" ]] || exit 0
event="$(jq -r '.hook_event_name // "UserPromptSubmit"' <<<"$input")"
guard=""
if [[ "${1:-}" == guard ]]; then
  guard=1
  [[ "$event" == PreToolUse ]] || exit 0
else
  [[ "$event" == UserPromptSubmit || "$event" == PostToolUse ]] || exit 0
fi

# a read or search: Read, Grep, Glob, or a Bash line starting as one (after a cd or env settings); other Bash ends here
is_read() {
  case "$(jq -r '.tool_name // empty' <<<"$input")" in
    Bash | Read | Grep | Glob)
      jq -e '.tool_name != "Bash" or ((.tool_input.command // "")
        | sub("^\\s*cd\\s+(\"[^\"]*\"|\u0027[^\u0027]*\u0027|\\S+)\\s*(&&|;)\\s*"; "") | sub("^\\s*(\\w+=\\S*\\s+)+"; "")
        | gsub("\\s2>\\s*\\S+"; "")
        | test("^\\s*(grep|rg|find|awk|nl|ls|wc|head|tail|sed\\s+-[A-Za-z]*n[A-Za-z]*|cat\\s+[^<>]*$"
            + "|git\\s+(grep|show|log|diff|blame))(\\s|$)"))' \
        <<<"$input" >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}
reading=""
is_read && reading=1
[[ -z "$guard" || -n "$reading" ]] || exit 0
# a subagent's own Agent or SendMessage call is no coordinator's; its reads reach only the whole-file note
agent=""
[[ "$event" == UserPromptSubmit ]] || agent="$(jq -r '.agent_id // empty' <<<"$input")"
[[ -z "$agent" || -n "$reading" ]] || exit 0
[[ -z "$guard" || -z "$agent" ]] || exit 0

project="${CLAUDE_PROJECT_DIR:-$(jq -r '.cwd // empty' <<<"$input")}"
[[ -n "$project" ]] && project="$(kit_project_root "$project")"
rdir="$(kit_state_dir review "$project")" || exit 0
reads="$rdir/$session.reads"
[[ "$event" == UserPromptSubmit ]] && rm -rf "$reads" "$reads".*

# context = what the last main-session reply read: fresh input + cache reads + cache writes; the tail is enough
context_used() {
  tail -n 2000 "$transcript" | jq -R 'fromjson? // empty | select(.type == "assistant" and .isSidechain != true)
  | .message.usage // empty | (.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)
  | select(. > 0)' 2>/dev/null | tail -n 1
}

if [[ -n "$guard" ]]; then
  block="$(kit_conf '.handoff.block_reads' 12)"
  ((block > 0)) || exit 0
  [[ -f "$reads" ]] || exit 0
  count=$(($(wc -c <"$reads")))
  ((count >= block)) || exit 0
  [[ -f "$reads.debug" ]] && exit 0
  used="$(context_used)"
  [[ -n "$used" ]] && ((used >= $(kit_conf '.handoff.reads_from' 0))) || exit 0
  # the escape line in a visible assistant text since the last user prompt
  if tail -n 2000 "$transcript" | jq -sR -e '
    def ptext: .message.content | if type == "string" then [.] else [.[]? | select(.type == "text") | .text] end | join("\n");
    def prompt: .type == "user" and .isMeta != true and .isCompactSummary != true and .isVisibleInTranscriptOnly != true
      and (.origin.kind // "") != "task-notification"
      and ([.message.content | arrays | .[] | select(.type == "tool_result")] | length == 0)
      and (ptext | length > 0 and (test("^\\s*(<local-command|<bash-|<task-notification|\\[Request interrupted)") | not));
    reduce (split("\n")[] | fromjson? // empty | select(.isSidechain != true)) as $l (false;
      if $l | prompt then false
      elif $l.type == "assistant" then . or any($l.message.content[]? | select(.type == "text") | .text;
        test("(^|\\n)[ \\t]*\\**[ \\t]*(ดีบักกับผู้ใช้|Debugging with user)[ \\t]*\\**[ \\t]*:"; "i"))
      else . end)' >/dev/null 2>&1; then
    mkdir -p "$rdir"
    : >"$reads.debug"
    exit 0
  fi
  cat >&2 <<MSG
$count reads or searches by the main session in this prompt (handoff.block_reads $block): send the rest of this search to an ai-kit:explorer subagent (it returns a file:line list; skill ai-kit:delegate), or put what is left to find in a committer's brief. Each read stays in every later call. While debugging with the user watching each step: first write a line starting "Debugging with user:" (or "ดีบักกับผู้ใช้:") with the reason, then read on; blocked right after writing that line in the same message → call again once. handoff.block_reads 0 in ai/kit/config.json turns this guard off.
MSG
  exit 2
fi

if [[ -n "$reading" ]]; then
  mkdir -p "$rdir"
  # one byte per read: an append stays whole when parallel reads run this hook at once
  [[ -n "$agent" ]] || printf . >>"$reads"

  # the file taken whole, against the tool's cwd (it follows a cd); docs under ai/ are read whole on purpose
  whole="$(jq -r 'if .tool_name == "Read" and .tool_input.offset == null and .tool_input.limit == null
      then .tool_input.file_path // empty
    elif .tool_name == "Bash"
      then (.tool_input.command // ""
        | capture("^\\s*cat\\s+[\"\u0027]?(?<f>[^\\s<>|;&\"\u0027]+)[\"\u0027]?\\s*$")? | .f) // empty
    else empty end' <<<"$input" 2>/dev/null || true)"
  big="$(kit_conf '.handoff.big_read' 300)"
  if [[ -n "$whole" ]] && ((big > 0)); then
    whole="$(kit_path "$whole")"
    cwd="$(kit_path "$(jq -r '.cwd // empty' <<<"$input")")"
    [[ -d "$cwd" ]] || cwd="$project"
    [[ "$whole" == /* || "$whole" =~ ^[A-Za-z]:/ ]] || whole="$cwd/$whole"
    case "$whole" in
      "$project/ai/"*) ;;
      *.ts | *.tsx | *.js | *.jsx | *.mjs | *.cjs | *.cs | *.go | *.dart | *.py | *.rb | *.java | *.kt | *.swift | \
        *.rs | *.php | *.vue | *.svelte | *.c | *.cc | *.cpp | *.h | *.sql | *.sh)
        if [[ -f "$whole" ]] && (($(wc -l <"$whole") >= big)) && mkdir "$reads.big$agent" 2>/dev/null; then
          note="${whole##*/} is $(($(wc -l <"$whole"))) lines, read whole. Next time find the symbol with grep -n and read only its line range: all of it stays in every later call."
          jq -n --arg n "$note" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $n}}'
          exit 0
        fi ;;
    esac
  fi

  [[ -z "$agent" ]] || exit 0
  limit="$(kit_conf '.handoff.max_reads' 4)"
  ((limit > 0)) || exit 0
  count=$(($(wc -c <"$reads")))
  # a step is claimed, not tested by modulo: parallel hooks may all see one total, or skip a multiple
  step=$((count / limit))
  ((step > 0)) || exit 0
  mkdir "$reads.$step" 2>/dev/null || exit 0
  used="$(context_used)"
  [[ -n "$used" ]] && ((used >= $(kit_conf '.handoff.reads_from' 0))) || exit 0
  block="$(kit_conf '.handoff.block_reads' 12)"
  blocknote=""
  ((block > 0)) && blocknote=" The main session is blocked at $block reads (handoff.block_reads); a line starting \"Debugging with user:\" lets reads pass."
  note="$count reads or searches since the last prompt in the main session at about $((used / 1000))k tokens of context; each result is paid again on every later call.$blocknote Send the rest of this search to an ai-kit:explorer subagent (sonnet from its frontmatter; Explore with model \"sonnet\" when the type is not loaded) that returns a file:line list, or put what is left to find in a committer's brief (skill ai-kit:delegate, heavy reads). The one grep the next edit needs stays here, and so do reads while debugging with the user watching each step."
  jq -n --arg n "$note" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $n}}'
  exit 0
fi

# a coordinator is never stopped by context: only a prompt gets the note
[[ "$event" == UserPromptSubmit ]] || exit 0
max="$(kit_conf '.handoff.max_context' 150000)"
used="$(context_used)"
[[ -n "$used" ]] || exit 0

mark="$rdir/$session.handoff"
# below the limit (again, after /compact): forget earlier nudges so the next crossing nudges
((used >= max)) || { rm -f "$mark"; exit 0; }
step=$(((used - max) / 50000))
prev=""
[[ -f "$mark" ]] && prev="$(cat "$mark")"
[[ -n "$prev" && "$prev" -ge "$step" ]] && exit 0
mkdir -p "$rdir"
printf '%s\n' "$step" >"$mark"

# far past the limit, with the Next session prompt asked for at an earlier crossing: a new request costs less in a
# fresh session, so the reply offers one first (handoff.fresh_after tokens past max_context; 0 = off)
fresh="$(kit_conf '.handoff.fresh_after' 100000)"
if [[ -n "$prev" ]] && ((fresh > 0 && used >= max + fresh)); then
  note="Context is about $((used / 1000))k tokens. Open the reply with one line: this request continues in a fresh session at a fraction of the cost per call; paste the Next session prompt from the last report followed by the request, nothing is lost (the repo and git hold the rest). Mid-task with state not in the repo: /compact naming what to keep. Leave the line out while a plan is still running, while debugging step by step with the user, or for a small follow-up fix to the work just done. Then do the request."
  jq -n --arg n "$note" --arg e "$event" '{hookSpecificOutput: {hookEventName: $e, additionalContext: $n}}'
  exit 0
fi

note="This session's context is about $((used / 1000))k tokens. Do not stop or shorten work for it: finish the current task or plan. When it is done, end the final report with the \"Next session\" item (CLAUDE.core.md) so the user can continue in a fresh session: a paste-ready prompt in a code block holding the goal, the job id (docs/shared-checkout.md §Jobs), the steps left, decisions made here and not in the repo, files to read first and open items; nothing the repo or git log already holds."
jq -n --arg n "$note" --arg e "$event" '{hookSpecificOutput: {hookEventName: $e, additionalContext: $n}}'
