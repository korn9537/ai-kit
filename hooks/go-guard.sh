#!/usr/bin/env bash
# PreToolUse guard (Edit|Write|MultiEdit|NotebookEdit, Agent|Task, Workflow, Bash): the main session changes nothing in
# the repo until the user said go to a summary (skill ai-kit:summarize). A change = an edit of a repo file (not .git/),
# a committer or doc-writer launch, a Workflow, or a Bash command that writes into the repo (lib.sh kit_bash_writes
# verdict w; an unsure r passes). Subagents (input agent_id) pass: they work from a brief the user approved.
# The turn = the user prompt after the last assistant reply that ended a turn (stop_reason not tool_use), plus prompts
# sent while it runs; a task notification (a background agent or Workflow ended) is no prompt, a continuous tick (a
# meta line "Continuous run|queue ") is one. It passes when:
#   a. the previous turn's replies hold a summary (a "6. Done when" item): this turn answers it; the rule, not this
#      hook, tells a go from a question or objection
#   b. a prompt of the turn is /ai-kit:continuous, /ai-kit:run-plan or a tick, or has a line that is or ends in a go
#      word (ทำเลย, go ahead, ไม่ต้องสรุป, a bare go; not after ไม่/อย่า/ยัง or don't/not), IDE and pasted blocks
#      removed; a launch or Workflow also passes while a continuous state file says running or launching
#   c. a reply of this turn holds a line starting "ข้ามสรุป:" or "Skip summary:" (not quoted), shown to the user
# Off with config summary.go_guard false. Gap: a skip line written in the same message as the call may not be in the
# transcript yet: the block message says to call again.
set -euo pipefail
command -v jq >/dev/null 2>&1 || exit 0
. "$(dirname "$0")/lib.sh"
input="$(cat)"
kit_root="$(kit_project_root "${CLAUDE_PROJECT_DIR:-$(jq -r '.cwd // empty' <<<"$input")}")"
# shellcheck disable=SC2034  # read by kit_conf in lib.sh
kit_config="$kit_root/ai/kit/config.json"
kit_enabled || exit 0
# kit_conf reads false as empty, so test the stringified value
[[ "$(kit_conf '.summary.go_guard | tostring' true)" == false ]] && exit 0
[[ -n "$(jq -r '.agent_id // empty' <<<"$input")" ]] && exit 0
transcript="$(jq -r '.transcript_path // empty' <<<"$input")"
[[ -n "$transcript" && -f "$transcript" ]] || exit 0
root="$(kit_path "$kit_root")"
root="${root%/}"

tool="$(jq -r '.tool_name // empty' <<<"$input")"
launch=0
case "$tool" in
  Edit | Write | MultiEdit | NotebookEdit)
    p="$(kit_path "$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<<"$input")")"
    case "$p" in "$root"/.git/*) exit 0 ;; "$root"/*) ;; *) exit 0 ;; esac
    ;;
  Agent | Task)
    jq -e '.tool_input | ((.subagent_type // "") | test("committer|doc-writer"))
      or ((.description // "") | test("^\\s*commit:"; "i"))' <<<"$input" >/dev/null 2>&1 || exit 0
    launch=1
    ;;
  Workflow) launch=1 ;;
  Bash)
    cmd="$(jq -r '.tool_input.command // empty' <<<"$input")"
    cwd="$(kit_path "$(jq -r '.cwd // empty' <<<"$input")")"
    here=0
    case "${cwd%/}/" in "$root"/*) here=1 ;; esac
    dirs="$(kit_conf '.code_dirs | map(gsub("(?<c>[\\\\^$.|?*+()\\[\\]{}])"; "\\\(.c)")) | join("|")' 'apps|src|packages|scripts|\.claude|\.githooks')"
    v="$(printf '%s\n\036\n' "$cmd" | kit_bash_writes "$root/" "$dirs" "$here" | tr -d '\n' || true)"
    [[ "$v" == w ]] || exit 0
    ;;
  *) exit 0 ;;
esac

if ((launch)); then
  rdir="$(kit_state_dir review "$kit_root" || true)"
  if [[ -n "$rdir" ]]; then
    for f in "$rdir"/continuous-*.json; do
      # live: running or launching, and a tick (every 30 minutes) within 90 minutes; a lost session's run is not
      [[ -f "$f" ]] && jq -e '(.running == true or .launching == true)
        and (now * 1000 - (.lastTick // .startedAt // 0) < 5400000)' "$f" >/dev/null 2>&1 && exit 0
    done
  fi
fi

# prev: reply texts of the previous turn; cur: of this turn; prompts: this turn's prompts
state="$(jq -nR '
  def ptext: .message.content | if type == "string" then [.] else [.[]? | select(.type == "text") | .text] end | join("\n");
  def tick: .type == "user" and (ptext | test("^\\s*Continuous (run|queue) "));
  def prompt: .type == "user" and .isMeta != true and .isCompactSummary != true and .isVisibleInTranscriptOnly != true
    and (.origin.kind // "") != "task-notification"
    and ([.message.content | arrays | .[] | select(.type == "tool_result")] | length == 0)
    and (ptext | length > 0 and (test("^\\s*(<local-command|<bash-|<task-notification|\\[Request interrupted)") | not));
  "(ทำเลย|ทำได้เลย|ลุยเลย|เอาเลย|จัดเลย|ไม่ต้องสรุป|go ahead|just do it)" as $g
  | ("^\\s*(" + $g + "|go|ok go)(\\s|[,.!:]|$)|" + $g + "\\s*(ครับ|ค่ะ|คับ|นะ)?\\s*[.!]*\\s*$") as $go
  | ("(ไม่|อย่า|ยัง)[^\\n]{0,12}?" + $g + "|(don.?t|do not|not|never)(\\s+\\w+){0,2}\\s+" + $g) as $neg
  | def goline: test($go; "i") and (gsub("ไม่ต้องสรุป"; " ") | test($neg; "i") | not)
      and (test("^\\s*go\\s+(?!ahead\\b)[a-z]"; "i") | not);
  reduce (inputs | fromjson? // empty | select(.isSidechain != true)) as $l (
    {prev: [], cur: [], prompts: [], ended: true, tick: false};
    if $l.type == "user" and ($l | ptext | test("^\\s*\\[Request interrupted")) then .ended = true
    # a tick keeps prev and cur: a summary shown before it is still the one the next user prompt answers
    elif $l | tick then .tick = true | .ended = false
    elif $l | prompt then
      if .ended then {prev: .cur, cur: [], prompts: [$l | ptext], ended: false, tick: false}
      else .prompts += [$l | ptext] end
    elif $l.type == "assistant" then
      .cur += [$l.message.content[]? | select(.type == "text") | .text]
      | .ended = (($l.message.stop_reason // "tool_use") != "tool_use")
    else . end)
  | {summary: any(.prev[]; test("(^|\\n)[\\s>*#-]*6\\.[\\s*]*Done when"; "i")),
     go: (.tick or any(.prompts[]; test("<command-name>\\s*/?ai-kit:(continuous|run-plan)\\s*</command-name>")
       or (gsub("<(?<t>ide_[a-z_]+|pasted_content|system-reminder)\\b[^>]*>[\\s\\S]*?</\\k<t>>"; "")
         | any(split("\n")[]; goline)))),
     skip: any(.cur[]; test("(^|\\n)[ \\t]*\\**[ \\t]*(ข้ามสรุป|Skip summary)[ \\t]*\\**[ \\t]*:"; "i"))}
  | if .summary then "summary" elif .go then "go" elif .skip then "skip" else "none" end' <"$transcript" 2>/dev/null || true)"
[[ "$state" == '"none"' ]] || exit 0

cat >&2 <<'MSG'
Blocked: no go from the user for this change (skill ai-kit:summarize). Show the summary (1. Goal ... 6. Done when),
end the turn and change nothing until the user says go. A change that needs no summary (the prompt names the exact
change and leaves nothing to choose, or a follow-up of a job the user approved in this session): first write a line
starting "ข้ามสรุป:" (or "Skip summary:") with the reason, then make the change; blocked right after writing that
line in the same message → call again once.
MSG
exit 2
