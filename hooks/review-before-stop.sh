#!/usr/bin/env bash
# Stop hook: code edited in this session after the last review → block the stop once and ask for a fresh-eyes
# review by the ai-kit:change-reviewer agent (CLAUDE.core.md "Delegation and report"). A review = an Agent call with
# that subagent_type, or a general-purpose one whose description contains review (not preview) and does not
# start "commit:" (fallback; lib.sh kit_is_reviewer). A launch whose tool_result is an error was denied and is no
# review; one with no result yet (background) counts. Docs (*.md), ai/usage records and files outside the repo do
# not count; a Bash command that writes into the repo counts (auto mode edits that way), judged per simple command
# (lib.sh kit_bash_writes on kit_split_cmd; the raw-text regex below when the splitter cannot follow the line): a
# redirect, tee, mv, cp or rm target in the repo (relative while the cwd, or a cd, is in it), sed/perl -i, a
# formatter, fixer, codemod or patch; a write naming only .md files does not. Edits by a finished commit subagent
# (ai-kit:committer or description "commit: ...") count too; one still running is skipped until it ends.
#
# A main-session reply with `Review closed: re-checked once` (not quoted) right after a re-check (the last review was
# a SendMessage) counts as a review. Gap: an unreviewed commit closed right after the previous re-check passes.
# Escape hatch: a user message starting with "ไม่ต้อง review" or "skip review" after the last edit.
# Mid-job: the last commit's job has a plan.mjs plan with batches left and this session's own commit, committer brief
# or Workflow run names that job → no review until its last batch (the job's one review).
# Comment-only: nothing but //, one-line /* */ or blank lines changed since the snapshot (review-snapshot.sh: the
# last review's tree, else the one session-start.sh took), or since the commit before the session began without one → no
# review. A Bash write is judged by those changed lines, not by the files its command names; a clean path that only
# other jobs' commits touched since the session began is dropped (a job this session named stays). Small: at most config
# review.skip_lines changed code lines, no new file, no path matching review.always, nothing reviewed yet (a fix
# after a review always goes to its re-check) → no review. Gap: a change to a path no Edit named is not counted when
# no Bash write was seen (a user hook's formatter, an unrecognized rename, a script that writes files); a repo
# checked out under /tmp or /private/tmp gets no Bash write counted at all (its paths read as scratch).
set -euo pipefail

if ! command -v jq >/dev/null 2>&1; then
  echo "review-before-stop: jq not installed, review not enforced" >&2
  exit 0
fi

. "$(dirname "$0")/lib.sh"
kit_enabled || exit 0
input="$(cat)"
[[ "$(jq -r '.stop_hook_active // false' <<<"$input")" == "true" ]] && exit 0

transcript="$(jq -r '.transcript_path // empty' <<<"$input")"
[[ -n "$transcript" && -f "$transcript" ]] || exit 0
project="${CLAUDE_PROJECT_DIR:-$(jq -r '.cwd // empty' <<<"$input")}"
[[ -n "$project" ]] && project="$(kit_project_root "$project")"
[[ -n "$project" ]] || exit 0
project="${project//\\//}"
project="${project%/}"

# norm, re_escape, only_md and code_write: shared by the transcript walk and the raw fallback below
read -r -d '' common_jq <<'JQ' || true
  # Windows: backslashes as / and the drive letter upper-case, so C:\repo and c:/repo compare equal
  def norm: gsub("\\\\"; "/") | if test("^[a-z]:/") then (.[0:1] | ascii_upcase) + .[1:] else . end;
  def re_escape: gsub("(?<c>[\\\\^$.|?*+()\\[\\]{}])"; "\\\(.c)");
  def only_md: [scan("[A-Za-z0-9_./-]+\\.[A-Za-z]{1,6}\\b")] | length > 0 and all(test("\\.md$"));
  # a write in code text (python -c, a heredoc body), which the splitter drops or keeps as one word
  def code_write: test("git apply|apply_patch|write_text|writeFileSync")
    or test("(\\.open\\(|open\\([^)]*, *)(mode *= *)?[\"'][wa][bt+]?[\"']");
JQ
# raw_jq: the raw-text regex, only for a command kit_split_cmd could not follow (verdict r)
read -r -d '' raw_jq <<'JQ' || true
  ($root | norm) as $root
  | ($root | re_escape) as $r
  # cd into the root, spelled with or without its trailing slash
  | ("cd [\"']?" + ($r | rtrimstr("/")) + "([/\"' ;&]|$)") as $cd
  | def ro_stage: test("^\\s*(grep|rg|ag|cat|ls|head|tail|wc|echo|printf|git +(log|show|diff|status|grep))(\\s|$)");
    # plainly read-only: one read-only command, or a pipe of them; no ; && || & newline, substitution, process
    # substitution or backtick, and no rg --pre (it runs a command)
    def readonly: (test(";|&&|\\|\\||\n|`|\\$\\(|<\\(|>\\(|--pre\\b") | not) and (gsub("[0-9]*>&[0-9]*"; "") | test("&") | not)
      and (split("|") | all(ro_stage));
    def has_heredoc: test("(?<!<)<<(?!<)");
    # write forms matched on the raw text: a quoted or odd-looking command still counts (a false hit costs one
    # reviewer, a miss skips the review)
    def gp: "\\bgit +(-[Cc] +(\"[^\"]*\"|'[^']*'|\\S+) +)*";
    def inplace($re): test($re) or (gsub("\"[^\"]*\"|'[^']*'"; "Q") | test($re));
    def raw_write:
      # sed and perl: -i within one command, read raw and with quoted text blanked (sed -e 's/a;b/c/' -i f): a later
      # command's flag is not sed's (sed -n 1p f; grep -i x). Here an escaped ' ; or | before -i ends the scan
      inplace("\\bg?sed\\b[^;&|\n]*\\s(-[A-Za-z]*i|--in-place)\\S*(\\s|$)(?![^;&|\n]*/(private/)?tmp/)")
      or inplace("\\bperl\\b[^;&|\n]*\\s-(?!M)[A-Za-z0-9]*i\\S*(\\s|$)(?![^;&|\n]*/(private/)?tmp/)")
      or test("\\bprettier\\b[^;&|\n]* (-w|--write)\\b")
      or test("\\bruff +format\\b(?![^;&|\n]*--(check|diff))")
      # patch: not --version/--help/--dry-run; with a heredoc a body line starting "patch" is text, so only after a
      # space or operator, or at a line start followed by an option or a redirect
      or (if has_heredoc then test("(\\A|[ \t;&|(/])patch(?![\\w-])(?![^;&|\n]*--(version|help|dry-run))")
            or test("\npatch(?=[ \t]+[-<])(?![^;&|\n]*--(version|help|dry-run))")
          else test("(^|[\\s;&|(/])patch(?![\\w-])(?![^;&|\n]*--(version|help|dry-run))") end)
      or test(gp + "checkout\\b[^;&|\n]* -- ")
      # restore: judged per command, a --staged-only restore beside a worktree one does not excuse it
      or any(splits("[;&|\n]+"); test(gp + "restore\\b") and ((test("--staged") | not) or test("--worktree|\\s-W\\b")))
      # package scripts: fix, lint-fix, lint_fix, autofix, prettier-format, format:all; not prefix or check-format
      or test("\\b(npm|pnpm|yarn|bun) +(run +)?(?!prefix(?![\\w-])|[\\w:-]*check[-_:]?format)[\\w:-]*(fix|format)(:[\\w:-]+)?(?=[\\s;&|)\"']|$)");
  def writes_repo($in):
      (raw_write and (readonly | not))
      # as a command word: a codemod or a fixing formatter; mv/cp/rm on a repo path, or after cd into the repo
      or test("(^|[;&|(\n] *)(npx +|node +|bun +)?[\\w./-]*(codemod|jscodeshift)")
      or test("(^|[;&|(\n] *)(npx +|pnpm +(exec +)?|yarn +|bunx +)?[\\w./-]*(eslint|prettier|biome|stylelint|ruff)\\b[^;&|\n]*--(fix|write)\\b|gofmt +-w|dotnet +format")
      or test("(^|[;&|(\n] *)(git +)?(mv|cp|rm)\\b[^;&|\n]*(" + $r + "|[ \"'](\\./)?(" + $dirs + ")/)")
      or (test($cd) and test("(^|[;&|(\n] *)(git +)?(mv|cp|rm) (?![^;&|\n]*(/tmp|/private/tmp|\\$\\{?TMP))"))
      # quoted text is one word Q: a > inside jq, awk or echo quotes is no redirect, a quoted target still counts
      or ($in and (test("(^|[;&|(\n] *)(git +)?(mv|cp|rm)\\b[^;&|\n]*(/tmp|/private/tmp|\\$\\{?TMP)") | not)
          and (gsub("\"[^\"]*\"|'[^']*'"; "Q") | test("(^|[;&|(\n] *)(git +)?(mv|cp|rm)\\b[^;&|\n]* (?![-/~$])[\\w.]")))
      or test("(>>?|tee) *[\"']?(\\./|\\$\\{?\\w+\\}?/)?(" + $r + "|(" + $dirs + ")/)")
      # > and | inside quotes (a grep or jq pattern) are blanked, so a quoted target still shows its path
      or (test($cd) and (gsub("(?<m>\"[^\"]*\"|'[^']*')"; .m | gsub("[<>|]"; "_"))
          | test("(^|[^0-9&>])(>>?|tee) *(?![\"']?(/dev/|/tmp|/private/tmp|&))[^ ]")))
      or ($in and (gsub("\"[^\"]*\"|'[^']*'"; "Q") | test("(^|[\\s;&|(])>>? *(?![/~$&(])[\\w.]|(^|[;&|(\n] *)tee +(-a +)?(?![-/~$])[\\w.]")));
    .
JQ
read -r -d '' events_jq <<'JQ' || true
  ($root | norm) as $root
  | fromjson? // empty
  | select((.isSidechain == true) == $side)
  | .timestamp as $ts
  # $in: the command ran with its cwd in the repo
  | ((.cwd // "") | norm | rtrimstr("/") + "/" | startswith($root)) as $in
  | if .type == "assistant" then
      .message.content | arrays | .[]
      | if .type == "text" and ($side | not)
             and ((.text // "") | test("(?<![\"`'\u201c])Review closed: re-checked once"; "i")) then
          {k: "closed", ts: $ts}
        elif .type != "tool_use" then empty
        elif (.name | test("^(Edit|Write|MultiEdit|NotebookEdit)$")) then
          ((.input.file_path // .input.notebook_path // "") | norm) as $p
          | select(($p | startswith($root)) and ($p | test("\\.md$") | not))
          | {k: "edit", p: ($p | ltrimstr($root)), ts: $ts}
        elif .name == "Bash" then
          (.input.command // "") as $c
          | if $c | code_write and (only_md | not) then {k: "edit", p: "(via Bash)", ts: $ts}
            else {k: "bash", c: $c, in: $in, ts: $ts} end
        elif $side then empty
        elif (.name == "Agent" or .name == "Task")
             and (.input | kit_is_reviewer) then
          {k: "review", ts: $ts, recheck: false, id: .id}
        elif .name == "SendMessage" and ((.input.summary // "") | kit_review_text) then
          {k: "review", ts: $ts, recheck: true, id: .id}
        else empty end
    elif $side then empty
    elif .type == "user" then
      # a denied or failed call: its launch is no review (a result not yet there, a background launch, still counts)
      ((.message.content | arrays | .[] | select(.type == "tool_result" and .is_error == true))
        | {k: "denied", id: .tool_use_id, ts: $ts}),
      (if .isMeta == true then empty else
        (.message.content | if type == "string" then [.] else [.[]? | select(.type == "text") | .text] end)
        | select(any(.[]; (startswith("<") | not) and test("^\\s*(ไม่ต้อง ?review|skip review)"; "i")))
        | {k: "review", ts: $ts} end)
    else empty end
JQ
events_jq="$KIT_REVIEWER_JQ$common_jq$events_jq"
read -r -d '' tail_jq <<'JQ' || true
  # a Bash event becomes an edit by its verdict ($v, one character per Bash event): w, or r and the raw regex; a root
  # holding a character the splitter cuts at (space, parenthesis) is read raw where the command names it
  ($root | rtrimstr("/") | test("[ \t()|;&<>`'\"#\\\\]")) as $odd
  | [foreach .[] as $e (-1; if $e.k == "bash" then . + 1 else . end;
    if $e.k != "bash" then $e
    elif $v[.:. + 1] == "w" or (($v[.:. + 1] != "-" or ($odd and ($e.c | contains($root | rtrimstr("/")))))
        and ($e.c | writes_repo($e.in) and (only_md | not))) then
      {k: "edit", p: "(via Bash)", ts: $e.ts}
    else empty end)]
  | [.[] | select(.k == "denied") | .id] as $denied
  | map(select(.k != "denied" and ((.k == "review" and .id != null and (.id as $i | any($denied[]; . == $i))) | not)))
  | sort_by(.ts) | . as $e
  | [range(length) as $i | $e[$i]
     | if .k != "closed" then . elif ([$e[:$i][] | select(.k == "review")] | last | .recheck) == true then .k = "review" else empty end]
  | . as $x | (map(.k == "review") | rindex(true)) as $last
  # state of the last review: fresh agent, SendMessage re-check, or none (none yet, skip, closed)
  | {state: (if $last == null then "none" else {"true": "recheck", "false": "reviewed"}[$x[$last].recheck | tostring] // "none" end),
     files: ((if $last == null then $x else $x[($last + 1):] end) | map(select(.k == "edit") | .p) | unique)}
JQ
# config code_dirs: top-level folders a Bash redirect writes code into
dirs="$(kit_conf '.code_dirs | map(gsub("(?<c>[\\\\^$.|?*+()\\[\\]{}])"; "\\\(.c)")) | join("|")' 'apps|src|packages|scripts|\.claude|\.githooks')"
events="$(jq -R --arg root "$project/" --arg dirs "$dirs" --argjson side false "$events_jq" "$transcript")" || {
  echo "review-before-stop: could not read the transcript, review not enforced" >&2
  exit 0
}
# <session>/subagents/agent-*.jsonl + .meta.json; reviewers and analysts never count (their greps look like writes)
for sub in "${transcript%.jsonl}"/subagents/agent-*.jsonl; do
  [[ -f "$sub" ]] || continue
  jq -e '(.agentType // "" | test("committer")) or (.description // "" | test("^\\s*commit:"; "i"))' \
    "${sub%.jsonl}.meta.json" >/dev/null 2>&1 || continue
  # finished = last assistant line is the handback call, or an end_turn reply with no tool call (null = still writing)
  done_="$(jq -R 'fromjson? // empty | select(.type == "assistant")
    | ([.message.content[]? | select(.type == "tool_use") | .name]) as $t
    | ($t == ["SubagentHandback"]) or ($t == [] and .message.stop_reason == "end_turn")' "$sub" 2>/dev/null | tail -n 1)"
  [[ "$done_" == "true" ]] || continue
  events+=$'\n'"$(jq -R --arg root "$project/" --arg dirs "$dirs" --argjson side true "$events_jq" "$sub" || true)"
done
# the reply being stopped may not be in the transcript yet: read it from the hook input as the newest event
last="$(jq -c '.last_assistant_message // empty | strings
  | {type: "assistant", timestamp: "9999", message: {content: [{type: "text", text: .}]}}' <<<"$input" 2>/dev/null || true)"
[[ -n "$last" ]] && events+=$'\n'"$(jq -R --arg root "$project/" --arg dirs "$dirs" --argjson side false "$events_jq" <<<"$last" || true)"
# each Bash command judged per simple command (lib.sh kit_bash_writes), all in one awk run
flags="$(jq -j 'select(.k == "bash") | if .in then "1" else "0" end' <<<"$events")"
verdicts="$(jq -j 'select(.k == "bash") | .c + "\n\u001e\n"' <<<"$events" |
  kit_bash_writes "$project/" "$dirs" "$flags" | tr -d '\n' || true)"
result="$(jq -cs --arg v "$verdicts" --arg root "$project/" --arg dirs "$dirs" "$common_jq$raw_jq | $tail_jq" \
  <<<"$events")"
files="$(jq -r '.files[]' <<<"$result")"
[[ -n "$files" ]] || exit 0
state="$(jq -r '.state' <<<"$result")"

# diff only the paths this session edited (other sessions share the checkout), all when via Bash
specs=(.)
if ! grep -qxF '(via Bash)' <<<"$files"; then
  specs=()
  while IFS= read -r f; do specs+=(":(literal)$f"); done <<<"$files"
fi
code_since() {  # $1 $2 = trees/commits to diff ($2 empty → the work tree); prints the changed code lines (lib.sh)
  kit_code_lines "$project" "$1" ${2:+"$2"} -- "${specs[@]}"
}

session="$(jq -r '.session_id // empty' <<<"$input")"
rdir="$(kit_state_dir review "$project" || true)"
snapshot=""
[[ -n "$session" && -n "$rdir" && -f "$rdir/$session" ]] && snapshot="$(cat "$rdir/$session")"
# the tree is unreferenced, so gc may have pruned it: then judge as without a snapshot
[[ -n "$snapshot" ]] && ! git -C "$project" cat-file -e "$snapshot^{tree}" 2>/dev/null && snapshot=""
changed="" new_files="" paths=""
if [[ -n "$snapshot" ]]; then
  # Both sides built by review-snapshot.sh, so untracked files compare line by line too.
  now_tree="$("$(dirname "$0")/review-snapshot.sh" --tree "$project" 2>/dev/null || true)"
  if [[ -n "$now_tree" ]]; then
    changed="$(code_since "$snapshot" "$now_tree")"
    [[ -z "$changed" ]] && exit 0
    new_files="$(git -C "$project" diff --name-only --diff-filter=A "$snapshot" "$now_tree" -- "${specs[@]}" ':(exclude)*.md' ':(exclude)ai/usage' || true)"
    paths="$(git -C "$project" diff --name-only "$snapshot" "$now_tree" -- "${specs[@]}" ':(exclude)*.md' ':(exclude)ai/usage' || true)"
  fi
else
  since="$(jq -R 'fromjson? // empty | .timestamp // empty' -r "$transcript" | head -1 || true)"
  base="$(git -C "$project" rev-list -1 --before="$since" HEAD 2>/dev/null || true)"
  if [[ -n "$since" && -n "$base" ]]; then
    new_files="$(git -C "$project" ls-files --others --exclude-standard -- "${specs[@]}" ':(exclude)*.md' ':(exclude)ai/usage' || true)"
    changed="$(code_since "$base")"
    [[ -z "$new_files" && -z "$changed" ]] && exit 0
    new_files+=$'\n'"$(git -C "$project" diff --name-only --diff-filter=A "$base" -- "${specs[@]}" ':(exclude)*.md' ':(exclude)ai/usage' || true)"
    paths="$(git -C "$project" diff --name-only "$base" -- "${specs[@]}" ':(exclude)*.md' ':(exclude)ai/usage' || true)"
  fi
fi
# jq filter: prints "named" when a tool call of this session carries the job id $job (see the mid-job note below)
read -r -d '' named_jq <<'JQ' || true
  ("(^|[\\n\\t \"'`])Job: " + $job + "($|[\\n\\t \"'`])") as $re
  | select(.type == "assistant") | .message.content[]? | select(.type == "tool_use") | (.input // {}) as $i
  | select((.name == "Bash" and (($i.command // "") | test("git( +-[Cc] +\\S+)* +commit") and test($re)))
      or ((.name == "Agent" or .name == "Task") and ((($i.subagent_type // "") | test("committer"))
        or (($i.description // "") | test("^\\s*commit:"; "i"))) and (($i.prompt // "") | test($re)))
      or (.name == "Workflow" and ((($i.args // "") | tostring | test("\"job\": *\"" + $job + "\""))
        or (($i.scriptPath // "") | test("(^|[/\\\\])run-plan-" + $job + "\\.js$")))))
  | "named"
JQ
# via Bash: drop a clean path whose every commit since the session began has a Job trailer and none of those jobs is
# one this session named (another session's job commit); a dirty path or a commit without a trailer stays
if grep -qxF '(via Bash)' <<<"$files" && [[ -n "$paths" ]]; then
  s_since="$(jq -R 'fromjson? // empty | .timestamp // empty' -r "$transcript" | head -1 || true)"
  if [[ -n "$s_since" ]]; then
    dirty="$( (git -C "$project" diff --name-only HEAD -- . || true; git -C "$project" ls-files --others --exclude-standard || true) )"
    kept=""
    job_named=$'\n'  # one "<id> named|none" line per job id already scanned (no associative array: bash 3.2)
    while IFS= read -r p; do
      [[ -n "$p" ]] || continue
      if ! grep -qxF -- "$p" <<<"$dirty" && ! grep -qxF -- "$p" <<<"$files"; then
        log="$(git -C "$project" log --since="$s_since" --format='%H%x1f%(trailers:key=Job,valueonly,separator=%x2c)' -- ":(literal)$p" 2>/dev/null || true)"
        ok=1
        [[ -n "$log" ]] || ok=0
        while IFS=$'\x1f' read -r _ ids; do
          [[ -n "${ids// /}" ]] || { ok=0; break; }
          for id in ${ids//,/ }; do
            if [[ "$job_named" != *$'\n'"$id "* ]]; then
              hit="$(jq -R --arg job "$id" "fromjson? // empty | $named_jq" "$transcript" 2>/dev/null | head -n 1 || true)"
              [[ -n "$hit" ]] && hit=named || hit=none
              job_named+="$id $hit"$'\n'
            fi
            [[ "$job_named" == *$'\n'"$id named"$'\n'* ]] && ok=0
          done
        done <<<"$log"
        ((ok)) && continue
      fi
      kept+="$p"$'\n'
    done <<<"$paths"
    kept="${kept%$'\n'}"
    [[ -n "$kept" ]] || exit 0
    if [[ "$kept" != "$paths" ]]; then
      paths="$kept"
      specs=()
      while IFS= read -r f; do specs+=(":(literal)$f"); done <<<"$paths"
      new_files="$(git -C "$project" ls-files --others --exclude-standard -- "${specs[@]}" ':(exclude)*.md' ':(exclude)ai/usage' || true)"
      if [[ -n "$snapshot" ]]; then
        new_files+=$'\n'"$(git -C "$project" diff --name-only --diff-filter=A "$snapshot" "$now_tree" -- "${specs[@]}" || true)"
        changed="$(code_since "$snapshot" "$now_tree")"
      else
        new_files+=$'\n'"$(git -C "$project" diff --name-only --diff-filter=A "$base" -- "${specs[@]}" || true)"
        changed="$(code_since "$base")"
      fi
      [[ -z "$changed" && -z "${new_files//$'\n'/}" ]] && exit 0
    fi
  fi
fi
# mid-job: the job of the last commit has a plan.mjs plan with batches left, and this session itself named that job
# → the job's one review comes after its last batch, not at this stop. Named = one of its own tool calls: a Bash
# `git commit` carrying the trailer, a committer brief carrying it, or a Workflow run of that job (its args, or the
# job's staged copy `run-plan-<job>.js` it was launched from with none); the exact id, so
# `git log` output in a tool result or a job sharing its prefix does not count, and another session's plan never does.
# Only while every path changed since the snapshot is one the plan names (its briefs, accept, tests, alsoInScope) or a
# file the job's commits touched (plan.mjs scope): an edit outside it goes to the normal review, naming the paths.
# After a Bash edit a dirty path or one with a commit lacking a Job trailer is kept, so it asks for review. A kit error
# (no node, scope failing) passes, as before
outside=""
if command -v node >/dev/null 2>&1 && compgen -G "$project/ai/plans/*.md" >/dev/null; then
  job="$(git -C "$project" log -1 --format=%B 2>/dev/null | sed -n 's/^Job: \([0-9a-z-]*\)$/\1/p' | tail -n 1 || true)"
  if [[ -n "$job" && -f "$project/ai/plans/$job.md" ]] &&
    [[ -n "$(jq -R --arg job "$job" "fromjson? // empty | $named_jq" "$transcript" 2>/dev/null | head -n 1 || true)" ]]; then
    left="$(cd "$project" && node "$kit_plugin/scripts/plan.mjs" status "$job" --quick 2>/dev/null || true)"
    if [[ "$left" == *"; ready "* || "$left" == *"; waiting "* ]]; then
      # stderr apart from the path list: a node warning must not read as a path outside the plan
      scope_err="$(mktemp 2>/dev/null || true)"
      if outside="$(cd "$project" && node "$kit_plugin/scripts/plan.mjs" scope "$job" --outside <<<"$paths" 2>"${scope_err:-/dev/null}")"; then
        [[ -n "$scope_err" ]] && rm -f "$scope_err"
        [[ -z "$outside" ]] && exit 0
      else
        echo "ai-kit: plan.mjs scope failed, mid-plan stop passes: $(head -n 1 "${scope_err:-/dev/null}")" >&2
        [[ -n "$scope_err" ]] && rm -f "$scope_err"
        exit 0
      fi
    fi
  fi
fi
skip_lines="$(kit_conf '.review.skip_lines' 10)"
always="$(kit_conf '.review.always' '(^|/)(migrations?|schema|auth|permissions?|polic(y|ies))([/._-]|$)|\.(sql|prisma)$')"
# JS-style regex (jq test, as the other config patterns); an invalid one counts as a match
hits_always() { jq -Rse --arg re "$always" 'split("\n") | any(.[]; test($re; "i"))' <<<"$paths" >/dev/null 2>&1 \
  || [[ $? -ne 1 ]]; }
# a failed diff prints one line: it says nothing about the size of the change
if [[ "$state" == none && -n "$changed" && "$changed" != *"(git diff failed)"* && -z "${new_files//$'\n'/}" ]] &&
  (($(wc -l <<<"$changed") <= skip_lines)) && ! hits_always; then
  exit 0
fi

# a project override (config.json models) replaces the frontmatter model and effort
rov="$(kit_model_override change-reviewer opus)"
rtxt="opus, medium effort from its
frontmatter; pass no model or effort"
rfb='model \"opus\", effort \"medium\"'
if [[ -n "$rov" ]]; then
  rtxt="the project sets $rov in ai/kit/config.json models; pass them on the Agent call"
  rfb="$rov (the project's models override)"
fi
launch="launch a fresh Agent with subagent_type \"ai-kit:change-reviewer\", run_in_background: true, one for the whole job, launched once when the job's last
commit is made (a stop before it, the job going on in a later turn: review what is there so far, and a later stop
reviews only what came after), never an earlier review's reviewer ($rtxt). Agent type not loaded (plugin
enabled mid-session): general-purpose with $rfb, description containing \"review\", told to follow
$kit_plugin/agents/change-reviewer.md (\${CLAUDE_PLUGIN_ROOT} = $kit_plugin). Brief: the user's request in their
words, the summary's Done when checks if one was shown, the job's commits (\`git log --format=%h --grep '^Job: <id>$'\`), the files listed below (all of them: a cut list names the file that holds the rest) and their
\`git diff <first>^..HEAD -- <files> ':(exclude)ai/usage'\` (first = the job's first commit; other sessions share
the checkout, so a hunk no commit of this job made is not in scope) and \`git diff -- <files>\` for what is not
committed yet. Fix every CONFIRMED finding, judge each
PLAUSIBLE one. Until it reports, end the turn with one line saying the review is running; the final report comes
after. Report the review under \"Checked\"."
case "$state" in
  reviewed) reason="Code changed since the last review. Fixes for its findings: SendMessage that reviewer only the
fix diff, summary containing \"review\", once. New work instead: $launch" ;;
  recheck) reason="Code changed since the re-check. Fixes for its findings, none of them a CONFIRMED data or rule
issue left: write under \"Checked\" as plain text with no quotes or backticks:
Review closed: re-checked once, no third pass. Then stop. New work instead: $launch" ;;
  *) reason="Code changed with no review yet: $launch" ;;
esac
# a long list goes to a file beside the snapshot: the reason stays in the main context for every later call
# (kit 2.58.2: 7.4k characters per block against 1.7k in 2.54.0)
list_cap=30
capped() {  # $1 = list, $2 = file suffix; prints at most list_cap lines, then where the full list is
  local n
  n="$(grep -c . <<<"$1")"
  if ((n <= list_cap)) || [[ -z "$rdir" || -z "$session" ]] || ! mkdir -p "$rdir" ||
    ! printf '%s\n' "$1" >"$rdir/$session.$2"; then
    printf '%s' "$1"
    return
  fi
  head -n "$list_cap" <<<"$1"
  printf '+%s more; the full list of %s: %s' "$((n - list_cap))" "$n" "$rdir/$session.$2"
}
reason+=$'\n'"Files:"$'\n'"$(capped "$files" files)"
[[ -n "$outside" ]] && reason+=$'\n'"Paths outside the open plan of job $job (so the plan's pass did not apply):"$'\n'"$(capped "$outside" outside)"

jq -n --arg r "$reason" '{decision: "block", reason: $r}'
