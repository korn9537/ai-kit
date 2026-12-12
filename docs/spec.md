# ai-kit spec

Reader: agents changing the kit. What each file does and which process calls it. Behavior detail lives in the
file named; this file is the map. Name every file below `agents/`, `commands/`, `hooks/`, `githooks/`, `scripts/`,
`workflows/`, `docs/`, `templates/` or `conventions/` here.

Shape: a Claude Code plugin. `hooks/hooks.json` wires hooks, `commands/` are slash commands, `agents/` are subagents,
`CLAUDE.core.md` is injected at session start. Every hook exits 0 in a project without `ai/kit/` (`kit_enabled`).
A project holds its own settings in `ai/kit/` and two git shims in `.githooks/` that call `githooks/`.

## Files

### Plugin root

| File | Role |
|---|---|
| `.claude-plugin/plugin.json` | plugin name and version; the version is bumped on every release |
| `.claude-plugin/marketplace.json` | marketplace entry for `korn9537` |
| `CLAUDE.core.md` | the rules every session reads: Git, Language, Working conventions, Delegation and report (pointers to the `ai-kit:summarize` and `ai-kit:delegate` skills, then the final report); injected by `session-context.sh` (up to "Delegation and report") and `session-start.sh` (the rest); each half's size checked by `scripts/check-core-size.mjs` |
| `CHANGELOG.md` | one entry per version |
| `README.md` | install, settings, commands, editing the kit |
| `.gitattributes`, `.gitignore`, `LICENSE` | `.gitattributes` forces LF (the scripts must run from a Windows checkout); the others as named |
| `.github/ISSUE_TEMPLATE/proposal.md` | body of a kit proposal issue (`docs/kit-proposals.md`) |
| `.githooks/pre-commit` | the kit clone's own pre-commit: wrap, comment and file-size checks; the `CLAUDE.core.md` size check when it is staged |

### hooks/ (Claude Code hooks)

| File | Event | What it does |
|---|---|---|
| `hooks/hooks.json` | n/a | wires every script below to its event and matcher |
| `hooks/lib.sh` | sourced | `kit_enabled`, `kit_conf` (reads `ai/kit/config.json`), project root, path spelling, `kit_core` and `kit_inject` (the core text), `kit_memory_dir`, `kit_memory_re` and `kit_memory_msg` (the memory-dir regex and block message shared by `memory-guard.sh` and `bash-guard.sh`), `kit_state_dir` (the review, usage-cache, usage and decider state folders; twin of `scripts/lib/state-dirs.mjs`), `kit_split_cmd` (splits a Bash line into simple commands; quote characters removed, a quoted text stays one word; heredoc bodies and comments dropped; a `\006`` line marks a backtick; a `\036` line between commands batches them), `kit_bash_writes` (per command of a batch: w, - or r, whether a simple command of it writes into the repo; used by `review-before-stop.sh` and `go-guard.sh`), `kit_code_lines`, `kit_review_skippable`, `KIT_REVIEWER_JQ` (the reviewer test shared by `review-snapshot.sh` and `review-before-stop.sh`) |
| `hooks/session-context.sh` | SessionStart | injects the first half of `CLAUDE.core.md` |
| `hooks/session-start.sh` | SessionStart | injects the second half plus notes (unfiled proposals, open plans at most 1,000 characters, auto-memory files, stale unattended copies); writes `<git-common-dir>/ai-kit-root`; records the work tree as the review snapshot; flushes idle usage buffers |
| `hooks/bash-guard.sh` | PreToolUse Bash | blocks a sweeping `git add`/`git commit -a` (also `xargs git add`, `sh -c "..."` scripts, `git add $(...)`), a build command while `build_guard.port` listens, a Bash write into the auto-memory dir, and a whole test suite (a runner with no filter or path; `ALLOW_FULL_SUITE=1` skips) |
| `hooks/memory-guard.sh` | PreToolUse Write, Edit, MultiEdit, NotebookEdit | blocks writes into the auto-memory dir (Bash writes: `bash-guard.sh`) |
| `hooks/go-guard.sh` | PreToolUse Edit, Write, MultiEdit, NotebookEdit, Agent, Task, Workflow, Bash | blocks a main-session change (repo file edit, committer or doc-writer launch, Workflow, Bash write per `kit_bash_writes`) in a turn that answers no summary (`6. Done when` in the previous turn's replies), unless a prompt of the turn says go on (a line that is or ends in ทำเลย, go ahead, ..., not negated; `/ai-kit:continuous`, `/ai-kit:run-plan`, a continuous tick; a task notification is no prompt), a continuous run is live: running or launching, ticked within 90 minutes (launches), or a reply of the turn holds a `ข้ามสรุป:`/`Skip summary:` line; off with `summary.go_guard` false |
| `hooks/agent-model-guard.sh` | PreToolUse Agent, Task | blocks a general-purpose or Explore subagent launched without `model` |
| `hooks/ask-guard.sh` | PreToolUse AskUserQuestion | blocks an ask until `ai-kit:decider` returned OWNER within 30 minutes for each asked question (questions matched to verdict blocks by word overlap; a block serves one question once; verdict read by `decider.mjs guard`); lets it through when `decider.enabled` is false, the question matches `decider.always_owner`, or node is missing |
| `hooks/review-before-stop.sh` | Stop | blocks the final reply until `ai-kit:change-reviewer` reviewed the code edited since the last review (Edit/Write paths, and Bash commands judged per simple command by `kit_bash_writes`, the raw-text regex where the splitter cannot follow); passes small, comment-only, moved-only changes, and mid-plan stops whose changed paths all lie in `plan.mjs scope` |
| `hooks/review-snapshot.sh` | PostToolUse Agent, Task, SendMessage; also `--tree` from session-start | records the work tree when the main session calls a review, so the Stop hook can diff against it |
| `hooks/post-edit-check.sh` | PostToolUse Edit, Write, MultiEdit, Bash; PostToolUseFailure Bash; PreToolUse Bash with `mark` | runs the comment and doc checks and `ai/kit/post-edit.sh` on the edited file, in parallel; after a Bash call on the files it changed (marker from the `mark` run, `git status` mtime newer, 20 at most; not after a background call or a work-tree-rewriting git command) |
| `hooks/handoff-nudge.sh` | UserPromptSubmit; PostToolUse Bash, Read, Grep, Glob; PreToolUse Bash, Read, Grep, Glob with `guard` | context notes never block: "Next session" prompt past `handoff.max_context`, a fresh session or `/compact` offered `handoff.fresh_after` further on; send searches to a subagent; read a line range instead of a whole file; blocks the main session's read past `handoff.block_reads` (12; 0 off) per prompt unless a `ดีบักกับผู้ใช้:` / `Debugging with user:` line was shown |
| `hooks/kit-log.sh` | Stop (`stop`, `subagent-stop`), SubagentStop (`subagent-stop`), SessionEnd (`session-end`) | calls `usage.mjs` (`record`, `end`) and `decider.mjs sync`; buffers each round's token use; starts a detached send to the usage server at session end; logs decider verdicts until sent |

### githooks/ (git hooks, called by the project's `.githooks/` shims)

| File | Role |
|---|---|
| `githooks/pre-commit` | runs in order: backslash path, `check-docs`, `eslint-disable ... moved verbatim`, file size, prettier, `ai/kit/pre-commit.sh`, `check-comments`, `check-specs`, `kit.mjs check` when kit files are staged |
| `githooks/commit-msg` | requires exactly one `Job: <yyyy-mm-dd>-<slug>` trailer on a commit made under Claude Code (`CLAUDECODE=1`); a merge, a `fixup!`, `squash!` or `amend!` commit and a person's own commit pass; a job with `ai/plans/<id>.md` is refused a staged path outside `plan.mjs scope` (`*.md` exempt; `ALLOW_OUTSIDE_PLAN=1`) |

### agents/ (subagents)

| File | Model | Role |
|---|---|---|
| `agents/business-analyst.md` | opus medium | read-only analysis before a DB or business-rule change; 8-section report ending in Done when and Owner decisions |
| `agents/change-reviewer.md` | opus medium | read-only fresh review of a change (findings CONFIRMED or PLAUSIBLE), re-check mode, plan-review mode |
| `agents/committer.md` | sonnet medium | implements one batch, verifies once, makes one commit; reports hash, files, choices, open items |
| `agents/decider.md` | opus medium | decides a question the main session would put to the owner: DECIDED or OWNER with one recommendation; its verdict lines are logged |
| `agents/doc-writer.md` | sonnet medium | writes every new `ai/` file in the AI-only form (`docs/ai-docs.md`) and restyles existing ones for `/ai-kit:retrofit restyle`; restyle keeps every fact and table row; runs `check-docs`, does not commit; reports dropped history, doubtful claims, unresolved pointers |
| `agents/explorer.md` | sonnet medium | read-only code search for the main session: where the code is, what it does, the path from an entry point to the deciding line; returns `path:start-end` facts, no judgment |

### skills/ (model-invoked skills)

| File | Role |
|---|---|
| `skills/summarize/SKILL.md` | `ai-kit:summarize`, hidden from the `/` menu: the summary before every main-session change (when the BA runs, the six items from 1. Goal to 6. Done when, the wait for the user's go that `go-guard.sh` enforces, the `ข้ามสรุป:` skip line, `ai/decisions.md`); loaded before the first edit of a change |
| `skills/delegate/SKILL.md` | `ai-kit:delegate`, hidden from the `/` menu: agent model and effort, heavy reads to a subagent, code past the small-change limit to committers, several items to a plan, the run-plan runner and its plain-word modes; loaded before a subagent launch, a code edit past `review.skip_lines` or a plan |

### commands/ (slash commands)

| File | Role |
|---|---|
| `commands/init.md` | `kit.mjs init`, then check |
| `commands/check.md` | `kit.mjs check` |
| `commands/uninstall.md` | `kit.mjs uninstall` |
| `commands/retrofit.md` | fills the `ai/` layout from code and existing docs, one category per commit, from `kit.mjs inventory` |
| `commands/memory-export.md` | moves auto-memory files into repo files |
| `commands/harvest.md` | in the kit clone: lands accepted `proposal` issues |
| `commands/usage.md` | compares kit versions with `usage.mjs views v_kit_compare`, finds the largest driver in the newest versions' views and `digest`, and names the one change that cuts it |
| `commands/decisions.md` | prints the decider's decision log |
| `commands/jobs.md` | `jobs.mjs`: lists jobs or shows one job's commits and revert command |
| `commands/run-plan.md` | runs a multi-commit plan through `workflows/run-plan.js`; writes and closes the plan file with `plan.mjs` (`write`, `live`, `resume`, `close`, `mark`, `unmark`); `plan` writes only, `queue` runs open plans one at a time |
| `commands/continuous.md` | runs work to its end unattended: one ask, plan, retries failed committers, one report; state in `continuous.mjs` (`init`, `next`, `started`, `abandon`); `queue` runs every open plan in turn, state in `queue.mjs` |

### scripts/ (node and shell, run by hooks, commands and the pre-commit)

| File | Role |
|---|---|
| `scripts/kit.mjs` | dispatcher for `init`, `check`, `sync`, `unattended`, `uninstall`, `inventory` |
| `scripts/kit/shared.mjs` | constants and helpers more than one command uses: `kit` (plugin root), `root` (git top of cwd), git and file readers, the hook shim texts |
| `scripts/kit/sync.mjs` | `sync`: writes the generated copies in `ai/kit/`, `check.sh` (`CHECK_SH`) and `requires.txt`; `snapshotWarnings`, their drift check |
| `scripts/kit/check.mjs` | `check`: every warning and problem (`allWarnings`), also run by `init` |
| `scripts/kit/init.mjs` | `init`: `initFiles` wires the project, then sync and check |
| `scripts/kit/uninstall.mjs` | `uninstall [--purge]`: reverses `initFiles` |
| `scripts/kit/unattended.mjs` | `unattended`: rewrites `ai/kit/pre-commit.sh` to `$AI_KIT_RANGE`, then runs sync, which writes `requires.txt` |
| `scripts/kit/inventory.mjs` | `inventory`: read-only list of what a retrofit starts from |
| `scripts/check-core-size.mjs` | each half of `CLAUDE.core.md`, with an 80-character plugin path, under the 10,000-character SessionStart cap (the second half 2,000 under it, for `session-start.sh`'s notes); `--staged` reads the index; run by `.githooks/pre-commit` |
| `scripts/check-comments.mjs` | comment rule (`docs/code-comments.md`); `--size`: blocks an edit to a code file over 40,000 characters at HEAD unless it only moves lines (imports and a call site of a component the commit adds count as moved) |
| `scripts/check-docs.mjs` | doc rule on added lines (`docs/ai-docs.md`); `--wrap`: the kit clone's 120-character check |
| `scripts/check-specs.mjs` | screen spec links to the API, files, ids, index, routes with no API entry; warnings only |
| `scripts/lib/routes.mjs` | regex route extraction (Next, Nest, Express, FastAPI, Flask) and path-param normalizing |
| `scripts/usage.mjs` | `record`, `end`, `flush`, `send`, `digest` (`--compare <kitA> <kitB>`), `views <view>`, `migrate`, `refusal <rule-id>` (called by the git hooks): usage records sent to the usage server; `hooks`: counts of each hook's firings; `handoffs`: brief and report size per subagent role and the parent's re-reads of what a report named; `flow`: the process map of the main sessions from the server's flow views, text or `--html` |
| `scripts/lib/usage-collect.mjs` | reads session transcripts into per-agent token totals |
| `scripts/lib/usage-digest.mjs` | per-round record, prices, the fixed-size digest |
| `scripts/lib/usage-events.mjs` | a session's `/v1/events` rows (sessions, rounds, agents, calls, tools, hooks, compactions, commits) from its transcripts; POST chunks |
| `scripts/lib/usage-send.mjs` | `usage.mjs send`: whole-session send with `.sent`, refusals, decider logs, idle pass, detached spawn, `migrate` |
| `scripts/lib/usage-api.mjs` | usage API client: endpoint, project id, POST, paged GET, the views table |
| `scripts/lib/usage-lock.mjs` | the usage buffer lock and the per-session send lock |
| `scripts/lib/usage-flow.mjs` | `usage.mjs flow`: `v_flow_nodes` and `v_flow_edges` rows merged into one graph, the steps taken both ways, a text summary and an HTML page drawn with Mermaid |
| `scripts/lib/handoff-audit.mjs` | the transcript scan behind `usage.mjs handoffs` (per subagent: brief, report from text or `SubagentHandback`, searches and reads before its first edit, the parent's re-reads in its next 15 calls); counts only |
| `scripts/lib/hook-events.mjs` | `HOOK_EVENTS` (one table: id, hook file, anchor, transcript regex) and the transcript scan behind `usage.mjs hooks` |
| `scripts/decider.mjs` | `sync` (log verdicts), `guard` (for `ask-guard.sh`), `report` |
| `scripts/jobs.mjs` | job listing and revert plan from the `Job:` trailer |
| `scripts/plan.mjs` | plan file `ai/plans/<job>.md`: write (refuses a `heavy` batch naming more than 5 code files, `heavyFiles`; one the plan file already holds passes unless it names more), status from commits, resume (with `stale` since the plan's base and a live `running` marker), close, live, scope (the paths the plan names plus its commits' files; `--outside` filters stdin paths), queue (open plans oldest first, `shared` paths), mark and unmark (the run marker); `configModels` and `withConfigModels`: `write` and `resume` put the config's `models` into the args, replacing any the caller gave; the file format is in `scripts/lib/plan-file.mjs` and `live` in `scripts/lib/plan-live.mjs`, both re-exported |
| `scripts/lib/plan-file.mjs` | the plan file format and batch rules: `render`, `parse`, `merge`, `ordered`, `checkBatch` (also `visual` batches: accept names a screenshot path), `checkMaxSize`, `progress`, `resumeArgs`, `cleanModels` (config `models` without bad entries, with warnings), `MODEL_AGENTS`, `MODEL_NAMES`, `EFFORTS`, `JOB`, `SIZES` |
| `scripts/lib/plan-live.mjs` | `plan.mjs live`: `liveStatus` (one line per batch from a workflow transcript dir), `parseLabel`, `nodePath` |
| `scripts/continuous.mjs` | next step of a continuous run, from its state file; `init` refuses a wide heavy batch as `plan.mjs write` does and puts the config's `models` into the state's args |
| `scripts/queue.mjs` | queue state of `/ai-kit:continuous queue`: jobs in order, current job, outcomes, approvals |
| `scripts/lib/workflow-run.mjs` | `readRun`: a workflow's run file status and idle time, shared by `continuous.mjs` and `plan.mjs` |
| `scripts/review-needed.sh` | prints `skip` for a commit with no code line, else `review` |
| `scripts/lib/state-dirs.mjs` | paths of the `claude-review`, `claude-usage`, `claude-decider` state folders, and `claude-plan-run` (`planRunDir`, no shell twin); twin of `kit_state_dir` in `hooks/lib.sh` |
| `scripts/lib/is-main.mjs` | the one "is this the entry script" check, symlink-safe |
| `scripts/lib/` | note: modules with no CLI; every CLI entry point stays in `scripts/` (commands, hooks and project copies name those paths) |

### workflows/

| File | Role |
|---|---|
| `workflows/run-plan.js` | Workflow script: plan review, a committer per batch (a visual batch saves its Done when screenshots, and the job reviewer reads them first), one reviewer for the whole job, CONFIRMED fixes, a re-check, one more round |

### docs/ (read by agents on demand)

| File | Role |
|---|---|
| `docs/spec.md` | this file |
| `docs/hooks.md` | what each hook blocks, passes or notes, per event; the reader's view of `hooks/` (README points here) |
| `docs/ai-docs.md` | form of every doc under `ai/`: AI readers only, token-minimal |
| `docs/ai-layout.md` | the `ai/` layout, one template per doc type; §Runs without the plugin |
| `docs/code-comments.md` | the comment rule `check-comments.mjs` enforces |
| `docs/shared-checkout.md` | several sessions on one tree: staging, commit form, `Job:` trailer |
| `docs/plan-batching.md` | planning several items: batches, plan review, plan file, coordinator pipeline |
| `docs/handoffs.md` | what each step hands the next, on every route |
| `docs/owner-kinds.md` | the one list of what only the owner decides |
| `docs/kit-proposals.md` | filing and landing kit proposals |
| `docs/screen-specs.md` | screen and API specs when `ui.platforms` is set; route check when `ui.api` is set |

### conventions/ and templates/

| File | Role |
|---|---|
| `conventions/general.md` | rules for every repo; read by committer and reviewer |
| `conventions/csharp.md`, `dart.md`, `efcore.md` (adds to `csharp.md` and `sql.md`), `flutter.md` (adds to `dart.md`), `go.md`, `java.md`, `nestjs.md`, `python.md`, `react.md` (adds to `typescript.md`), `sql.md`, `typeorm.md`, `typescript.md` | per-language rules, applied when named in `config.json` `conventions` |
| `conventions/ui.md` | UI rules for web, mobile and tablet screens, applied when `ui` is named in `config.json` `conventions` |
| `conventions/unattended.md` | rules for a run with no person watching and no plugin |
| `templates/ai-kit-project/` | starter `ai/kit/` files copied by `init` when missing: `config.json`, `pre-commit.sh`, `post-edit.sh`, `review-checklist.md`, `analysis-sources.md` |
| `templates/ai/` | one template per `ai/` doc type, never copied by `init`: `api.md`, `data.md`, `decisions.md`, `feature.md`, `notes.md`, `plan.md`, `requirement.md`, `screen.md` |

### Files the kit creates or edits in a project

The `claude-review`, `claude-usage` and `claude-decider` folders below are resolved by `kit_state_dir` (`hooks/lib.sh`)
and `scripts/lib/state-dirs.mjs`, never by a path built in a caller.

| File | Written by | Read by |
|---|---|---|
| `ai/kit/config.json` | `init` | hooks, checks |
| `ai/kit/pre-commit.sh`, `post-edit.sh` | `init` (template), the project | `githooks/pre-commit`, `post-edit-check.sh` |
| `ai/kit/review-checklist.md` | `init` (template), the project | reviewer, committer, business-analyst |
| `ai/kit/analysis-sources.md` | `init` (template), the project | business-analyst, decider, `kit.mjs` |
| `ai/kit/kit-proposals.md` | a session | `session-start.sh` note, then filed as issues |
| `ai/plans/<job>.md` | `plan.mjs` | `session-start.sh` note, `plan.mjs resume`, `continuous.mjs` |
| `<git-common-dir>/claude-usage/<session>.jsonl`, `.transcript`, `.sent` | `usage.mjs record` (from `kit-log.sh stop`), `usage.mjs send` | the Stop summary line, `usage.mjs send` (the usage server holds the records: `digest`, `views`) |
| `<git-common-dir>/claude-usage/refusals/buffer.log` | `usage.mjs refusal` from `githooks/pre-commit` and `githooks/commit-msg` | `usage.mjs send`, then the server (`digest` `## refusals`, `--compare`) |
| `<git-common-dir>/claude-decider/log/<session>.<agent>.jsonl` | `decider.mjs sync` (from `kit-log.sh subagent-stop`) | `usage.mjs send`; `/ai-kit:decisions` (server plus unsent files) |
| `.githooks/pre-commit`, `.githooks/commit-msg` | `init` | git |
| `.claude/settings.json` (`autoMemoryEnabled: false`) | `init` | Claude Code, `kit.mjs check` |
| `.gitattributes` (LF rules for the shims and `ai/kit/*.sh`) | `init` | git |
| the pointer line in `CLAUDE.md` | `kit.mjs sync`, `init`, `unattended` | the unattended runner |
| `ai/kit/conventions/`, `checks/`, `check.sh`, `review-prompt.md`, `requires.txt` | `kit.mjs sync` (also run by `init` and `unattended`), only with `unattended: true` | runs without the plugin |
| `<git-common-dir>/ai-kit-root` | `init`, `session-start.sh` | the shims, to find the plugin |
| `<git-common-dir>/claude-usage/<session>.jsonl` | `usage.mjs record` | `usage.mjs end`, `flush` |
| `<git-dir>/claude-usage/<session>.json` | `usage.mjs record` (through `scripts/lib/usage-collect.mjs`) | `usage.mjs` (transcript read cache) |
| `<git-common-dir>/claude-usage/<session>.flushed`, lock files | `usage.mjs` | `usage.mjs` (flush marker, locks) |
| `<git-common-dir>/claude-decider/<session>.json` | `decider.mjs guard` | `decider.mjs guard` (which OWNER verdicts an ask already used; `used`: call ids spent whole (old format); `blocks`: `<call id>#<index>` blocks used) |
| `<git-common-dir>/claude-decider/.lock` | `decider.mjs guard` | `decider.mjs guard` (lock directory, one per folder, serialising the guard's read-match-write; older than 10 s is stale) |
| `<git-dir>/claude-review/<session>` | `review-snapshot.sh`, `session-start.sh` (the review snapshot tree) | `review-before-stop.sh` |
| `<git-dir>/claude-review/<session>.files`, `.outside` | `review-before-stop.sh` (the full edited-file list, or paths outside the open plan, when the block reason lists only the first 30) | the coordinator, for the reviewer brief |
| `<git-dir>/claude-review/bash-<tool_use_id>` | `post-edit-check.sh mark` (PreToolUse Bash) | `post-edit-check.sh` (PostToolUse and PostToolUseFailure Bash) lists files newer than it, then removes it; one older than a day is removed by the next `mark` |
| `<git-dir>/claude-review/<session>.reads`, `.handoff` | `handoff-nudge.sh` | `handoff-nudge.sh` (read count, note marks, debugging-escape marker) |
| `<git-dir>/claude-review/continuous-<job>.json` | `continuous.mjs` | `continuous.mjs`, `/ai-kit:continuous` |
| `<git-dir>/claude-review/continuous-queue.json` | `queue.mjs` | `queue.mjs`, `/ai-kit:continuous queue` |
| `<git-common-dir>/claude-plan-run/run-<job>.json` | `plan.mjs mark` (removed by `unmark`, `close`, or a read after its workflow completed) | `plan.mjs resume`, `queue` |
| `<project>/.claude/ai-kit/run-plan-<job>.js` | `plan.mjs write` and `resume`, `continuous.mjs next` (a `run` step), below the command's cwd (inside the session; `projectRoot` can sit above it): a copy of `workflows/run-plan.js`, since Workflow loads no `scriptPath` outside the session's folders, with the job's args in its `STAGED` line, so the session launches it with no `args` and the briefs stay out of its context (a `run-plan.js` copy without args when `next` has no `run` step); `**/.claude/ai-kit/` in `info/exclude` keeps it out of git status | the main session, as the Workflow's `scriptPath` |
| `<git-dir>/claude-review/plan-<job>.args.json` | `plan.mjs resume` | the main session, for the Workflow (`commands/run-plan.md`, `commands/continuous.md`) |
| `<git-dir>/claude-review/continuous-<job>.json.args.json` | `continuous.mjs` | the main session, for the Workflow (`commands/continuous.md`) |

`<git-dir>` is the work tree's own git dir, `<git-common-dir>` the one shared by all worktrees.

## Processes

Each step names the file that does it.

### P1 Session start

1. `session-context.sh` and `session-start.sh` inject `CLAUDE.core.md`.
2. `session-start.sh` adds notes: unfiled proposals, plans not closed (the session goes on only on the user's word),
   auto-memory files, stale unattended copies.
3. `session-start.sh` writes `ai-kit-root`, records the review snapshot, flushes usage buffers idle over 6 hours.

### P2 One task

1. Summary before every change, then the turn ends until the user says go; `go-guard.sh` blocks a main-session
   change in a turn that answers no summary, unless a prompt of the turn says go on or a `ข้ามสรุป:` line came first.
   A DB or business-rule change, or a check of how one works today, runs `business-analyst` first.
2. A question for the owner goes to `decider` first. `ask-guard.sh` blocks AskUserQuestion until it returned OWNER
   for each asked question; `decider.mjs guard` reads the verdict from the decider's own transcript.
3. A change over `review.skip_lines` code lines, or a new file, or a `review.always` path goes to `committer` batches;
   the main session edits only the rest. A code search a summary or brief needs goes to `explorer`, which returns
   `path:start-end` facts.
4. Every Edit runs `post-edit-check.sh`. Every Bash line passes `bash-guard.sh`; every subagent launch passes
   `agent-model-guard.sh`; memory writes pass `memory-guard.sh`; main-session changes pass `go-guard.sh`.
5. `review-snapshot.sh` records the work tree when the main session calls a review. Before the final reply
   `review-before-stop.sh` requires a review by `change-reviewer`, diffing against that snapshot (the one
   `session-start.sh` recorded when none). Findings on code just
   changed are fixed and re-checked once by the same reviewer; the reply then says "Review closed: re-checked once,
   no third pass". A user message "skip review" opts out.
6. The final reply is the numbered report (`CLAUDE.core.md` Delegation and report).
7. `kit-log.sh stop` records the round's tokens; `handoff-nudge.sh` adds notes when context or reads grow and
   blocks reads past `handoff.block_reads`.

### P3 Plan of several items

1. The main session lists the items and batches them (`docs/plan-batching.md`) and writes `ai/plans/<job>.md`
   (`plan.mjs write`). A fresh `change-reviewer` reviews the plan before the first commit: `workflows/run-plan.js`
   runs it for two batches or more (skipped for one); the main session runs it when it coordinates itself.
2. Two batches or more: `/ai-kit:run-plan` runs `workflows/run-plan.js`. One batch, or no Workflow tool: the main
   session coordinates by the same rules. `/ai-kit:continuous` runs the same at any size for a user who leaves.
3. Per batch: a `committer` implements, verifies once and commits with the `Job:` and `Batch:` trailers;
   `review-needed.sh` says whether the commit has a code line. After the last commit one fresh `change-reviewer`
   reviews the whole job (the files its commits touched, first commit's parent to the last), none when no commit
   has a code line; a `visual` batch's Done when names screenshots the committer saves and the reviewer reads first.
4. CONFIRMED findings go to a fix committer, then a narrow re-check; the workflow does one more round for what is left.
5. A batch counts as committed by its `Batch:` trailer (`plan.mjs status`, `resume`). The main session writes the
   one report from the batch reports and the job review (`docs/handoffs.md` §Back).

### P4 Commit

1. Stage named files (`bash-guard.sh` blocks a sweeping stage), read `git diff --cached --stat`, `git commit` with
   no paths.
2. `githooks/pre-commit` runs its checks (Files, githooks); a failure blocks with the fix and the bypass line.
3. `githooks/commit-msg` requires one `Job:` trailer.

### P5 Usage records

1. `kit-log.sh stop` runs `usage.mjs record`: it reads the session transcripts
   (`scripts/lib/usage-collect.mjs`) and appends the round's tokens to the buffer in the git common dir.
2. `kit-log.sh session-end` runs `usage.mjs end`: records the rest and starts a detached `usage.mjs send`, which posts
   the session's call-level events to the usage server. A crashed session is sent by `usage.mjs flush --idle` from
   `session-start.sh`; a failed send is retried by a session start once that session has been idle 6 h. Nothing is
   written under `ai/usage/`.
3. `usage.mjs digest` and `usage.mjs views <view>` read the server; `/ai-kit:usage` compares kit versions and names the
   largest driver.
4. `usage.mjs hooks [--since]` counts each kit hook's firings from the local transcripts; the table is
   `scripts/lib/hook-events.mjs`.

### P6 Decisions

1. `decider` returns DECIDED or OWNER verdict blocks.
2. `kit-log.sh subagent-stop` runs `decider.mjs sync`: it logs finished calls in the git common dir
   until `usage.mjs send` posts them.
   `/ai-kit:decisions` runs `decider.mjs report`.
3. `decider.mjs guard` (for `ask-guard.sh`) prints `owner` (every asked question has an unused OWNER block, now used),
   `pending` (a question has none and the newest call has no verdict lines yet), `decided` (detail: one
   `Question => Choice` line each), `unmatched` (detail: one line per question) or `none` (no unused call). An ask with
   no questions takes the newest unused call with an OWNER block whole; with no git dir, owner is never used up.
   Gap: a decider continued by SendMessage keeps its id, so its later verdicts are neither logged nor counted once used.

### P6b Jobs and memory

1. `/ai-kit:jobs` runs `jobs.mjs`: lists jobs by the `Job:` trailer, or shows one job's commits, files, migrations
   and the revert command.
2. `/ai-kit:memory-export` moves auto-memory files into repo files; `session-start.sh` and `kit.mjs check` point to it.

### P7 Install and lifecycle

1. `/ai-kit:init`: creates missing `ai/kit/` files, writes the two shims, sets `core.hooksPath`, sets
   `autoMemoryEnabled: false` in `.claude/settings.json`, adds the LF rules to `.gitattributes`, then `check`.
2. `kit.mjs check` verifies the wiring; the pre-commit runs it when kit files are staged.
3. `/ai-kit:uninstall`: reverses `init`; `ai/kit/` stays unless
   `--purge`. `/ai-kit:retrofit`: fills the `ai/` layout.
4. `kit.mjs unattended` turns a repo on (sets `unattended: true`, rewrites `ai/kit/pre-commit.sh`, writes
   `requires.txt`, runs `sync`); `kit.mjs sync` writes the generated copies a run without the plugin reads.

### P8 Editing the kit

1. Cross-repo improvements arrive as `proposal` issues; `/ai-kit:harvest` lands the accepted ones.
2. In the clone `.githooks/pre-commit` runs the wrap, comment and file-size checks. No tests, no CI.
   Work on a branch, review, bump `plugin.json`, add a `CHANGELOG.md`
   entry, add the new file to this spec, `git merge --ff-only`, tag `vX.Y.Z`, push `main` with the tag
   (`README.md` §Editing the kit).
