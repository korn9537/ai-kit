# Planning several items

Reader: AI agents. Applies when a request or plan holds more than one item (fixes, features, review findings,
upgrades). Goal: each file is read, verified and reviewed once per batch, not once per item.

## Before the first edit

1. **Inventory** in one pass (greps and reads sent together): each item → the files and functions it touches and the
   shared resources it needs (DB schema or migration, generated code, seed data, ports).
2. **Owner questions**: collect every owner decision (the four kinds) across all items and ask them in one message.
   An item waiting on an answer is skipped until answered, never built and then reverted.
3. **Batch**: items that touch the same file or function form one batch = one commit (one read, one verify, one
   review); the commit message names each item. A separate commit only for: a move-only split, a contract change
   (both sides in it), a migration or data change that may need its own revert.
   **Size** each batch (`size`, optional, default `normal`), the model and effort its committer runs at (§Coordinator
   pipeline):
   - `light`: docs-only, copy, config values, a codemod run, a rename, a move-only change.
   - `normal`: the default, including business rules or calculations that a business-analyst report and the brief
     already settle.
   - `heavy`: code-level difficulty only: a migration or data change on live data; transactions, concurrency,
     idempotency. A business rule is never heavy for being a rule. Keep a heavy batch to the hard part: the screens,
     the client and the other side's tests that build on it go to a following `normal` batch, unless that splits a
     contract change. A heavy batch names at most 5 code files in its brief and alsoInScope (not the
     `.md` docs it follows; a directory or glob counts as one): `plan.mjs write` and `continuous.mjs init` refuse
     more, unless `maxSize` clamps it below heavy; a batch the plan file already holds as heavy passes unless it
     now names more. A committer's context grows with every call, so a long opus batch costs the most of any
     role (kit 2.50.0: the five opus committers with 120 calls or more, 6 to 13 files each, were 42% of the opus
     committer cost, at a mean peak of 322k; kit 2.58.2: the 38 opus committers were 58% of the commit role's cost).
   **Visual** (`visual`, optional boolean, not a size): true when the result is judged by eye. Its `accept` states
   what a person sees and names the screenshot file(s) the committer saves (a `.png` path); `plan.mjs write` refuses
   a visual batch whose `accept` names none.
4. **Order**: a batch waits for another only when it needs that batch's code, schema or output, or shares a file or
   resource with it. Show the plan (batches, their items, what waits for what). An owner decision open → wait
   for the owner's go; none → go on, the user may correct it.
5. **Plan file**: two batches or more, or any run of `/ai-kit:run-plan` or `/ai-kit:continuous` → `plan.mjs write`
   before the first batch (§Plan file). One batch in the main session: none.
6. **Hot files** most items would touch (plan and state docs, decision log, roadmap, changelog, lockfile, generated
   clients): update once per batch, or once at the end of the plan, not once per item.

## Plan review

Before the first batch a fresh `ai-kit:change-reviewer` reads the plan, so what a review of the code would find
anyway is found before the code exists. Each batch carries, set when the plan is written:

- `risks`: how the batch can fail, one line each: state that changes while it runs (a deploy, another session), a
  partial failure, a call that hangs or repeats, an empty or huge input. Each is handled in the batch or said not to
  be; a batch with none says `none: <why>`.
- No tests: a batch neither writes nor runs one. `verify` is the build and typecheck; the rules live in the decisions
  and specs, and the job's reviewer reads the code (`hooks/bash-guard.sh` blocks a whole-suite run).
- `size`: the reviewer checks each batch's size against the criteria in §Before the first edit; one that does not fit
  is a PLAUSIBLE finding (kind claim) naming the batch.
- `visual`: a visual batch whose `accept` only restates the brief's mechanism (how it is built) instead of what a
  person sees, or names no screenshot, is a CONFIRMED finding.
- A statement a doc or brief makes about behavior is checked against the code when written, not after. A
  `path:start-end` from a BA, explorer or decider report of this turn is that check: copy it into the brief, and read
  again only what the report marks assumed or not found, or a file edited since.
- File size: a batch that edits a code file over 40,000 characters at HEAD with no move-only split planned before it
  is a CONFIRMED finding (kind claim): the pre-commit refuses the edit (`conventions/general.md` item 12), and the
  committer would learn it only once the batch is built.

The reviewer reads the plan and the code the batches touch, and reports per batch: a failure mode missing from
`risks`, a statement the code does not make true, two batches that conflict. A missing test is not a finding.
In the workflow its findings go into the brief of the batch they name (a CONFIRMED one is part of the batch, a
PLAUSIBLE one is judged and reported in `choices`) and into the result's `planReview`; the run does not stop for them.
A finding names every batch it concerns (a conflict names two); one naming none goes to every batch. The committer
reports a CONFIRMED finding it did not meet in `unmet`, and the job's reviewer and re-checks check it like Done
when. A plan of one batch gets no review. A resume or a
continuous retry reviews only the batches left, again: the findings of an earlier run live in its result
(`/ai-kit:continuous` keeps each run's in its state), not in the plan file.
Run as coordinator: launch the reviewer once, after showing the plan, and put its findings in the briefs the same way.
`plan.mjs write` and `continuous.mjs init` refuse a batch with no `risks`, or a bare `none`.

## Plan file

A plan lives in `ai/plans/<job>.md`, so a lost session loses no batch. `scripts/plan.mjs` owns the file: the batches
sit in it, the status does not. A batch has a commit when a commit of the job carries its `Batch: <id>` trailer, so no
one updates a status and no two sessions edit it. All of it runs from the project root (the repo, when `repo` is set).

- **Write**: the args of `commands/run-plan.md` step 2 go to a temp file, then `plan.mjs write <file>` before the first
  batch. It refuses what would fail later (a wait on a batch planned after it or outside this run, a batch with a commit
  or with no title or brief), or a file that would not come back as the plan or has a line over 120 columns (a job over
  113 characters, a very long key; a line the plan's file already holds is not refused), and commits the plan. Its
  `shared` output lists paths two briefs of batches with no commit name (a path needs a slash and an extension, so a
  root file or an extensionless one is not seen): merge those batches (`write --replace`) unless step 3 allows the
  split or the brief only mentions the file. It also
  refuses while other files are staged: commit those first. Run again on the same job, it adds new batches and updates
  known ones by id. `--replace` also drops the batches with no commit that the args leave out, for a plan renamed or cut
  after a refusal. A text too long for one line is stored as `{ "lines": [...] }`, so the file fits a 120-column doc
  check; `parse` joins it back.
- **Scope**: every file a batch will touch goes in its brief or `alsoInScope`, lockfiles, config and generated files
  included: `githooks/commit-msg` refuses staged non-`.md` paths the plan does not name (scope is the path-like tokens
  of each batch plus the files of the job's earlier commits).
- **Base**: each write records HEAD as `base` (kept when the batches are unchanged; a plan with none is read
  against the commit that added the plan file, and `resume` names it in `baseFrom`).
  `resume` lists as `stale` the files commits outside the job changed since `base`, within the scope of the batches
  left, or says `staleUnknown` (no base and no plan commit, or it left the branch's history). Briefs are then
  checked against the code; `write --rebase` records the code now as checked.
- **Run marker**: `plan.mjs mark <job> <dir> [task]` after the Workflow starts; resume and queue read it as `running`.
  It is over when the workflow's run file says completed; `plan.mjs unmark <job>` (the user's word) and close remove it.
- **Plan only**: `/ai-kit:run-plan plan` writes and commits the plan and stops; owner decisions are asked first.
- **Queue**: `/ai-kit:run-plan queue` (`plan.mjs queue` gives the order, oldest first) runs plans one at a time and
  stops at one that does not end clean or has a `running` marker; `/ai-kit:continuous queue` is the unattended form.
  Several sessions may write plans: each write commits only its plan file and
  refuses while other files are staged (a check, so a narrow race remains).
- **Status**: `plan.mjs status [job]`. A new session is told of every plan not closed; it says so to the user and
  goes on only on their word.
- **Resume**: `/ai-kit:run-plan resume [job]` (`commands/run-plan.md` §Resume).
- **Close**: `plan.mjs close <job>` deletes the plan in its own commit, once every batch has a commit and the report
  holds no batch under Open. An owner decision or a CONFIRMED finding left on a commit holds it through its batch.
- **Left work**: a commit says the batch ran, not that it ended clean. What is left of a `partial` batch goes back in
  as a new batch id through `write`, with what waited for it now waiting for that id. An owner's answer goes into the
  brief of its `blocked` batch through `write`, same id. The owner giving up the rest: `close <job> --drop`.
- A reverted batch still counts as committed: say so under Open and add a new batch id for it.
- `/ai-kit:check` warns of a plan with nothing left. A plan written by hand (`templates/ai/plan.md`) keeps its status
  table and is the author's to update; the script only gives that warning.

## While changing code

- **A bug or calculation fix covers its whole unit**: before committing, check every branch, column and caller of
  that function, query or report against the spec and fix every mismatch in the same commit. Fix one symptom, commit,
  then find the next one in the same unit: that is what this rule stops.
- **A mechanical change over many files** (rename, API migration, library upgrade): use the library's codemod or a
  script, not file-by-file edits. Several upgrades at once: list the breaking changes of all of them first, run each
  codemod (one commit each), then one manual pass per file for what is left of all of them and one typecheck.

## Coordinator pipeline

A plan of two batches or more runs as the run-plan workflow (`/ai-kit:run-plan`, `workflows/run-plan.js`): a
script applies the rules below, so no batch report enters the main session's context, no agent's end wakes it (each
wake re-reads that context) and the plan runs to its end in one go, with no context limit to hand over at. The main
session plans, passes the batches as args, answers the user while it runs and writes the one report. One batch, no
Workflow tool, or the call refused or failing to start: the main session is the coordinator and applies these rules
itself, its context kept small. The user naming a runner wins. `/ai-kit:continuous` runs the same workflow at any
batch count for a user who leaves: it tries failed committers again and writes the one report when nothing is
left to run.

- Each batch goes to a fresh background `ai-kit:committer` subagent (description `commit: <batch>`) that
  implements, verifies and commits it. Its own prompt carries the commit-subagent rules, read and verify-output
  discipline and report shape, so the brief holds only the batch. When that type is not loaded (plugin enabled
  mid-session), launch `general-purpose` with the model and effort of the batch's size (below) and the same
  description, told first to read and follow `<plugin root>/agents/committer.md`.
- A batch is one commit. A sweep over many modules (one rule fixed everywhere, a lint backlog) is one batch per
  module or per about ten files, never one subagent for the whole sweep: its context grows with every file read.
- The Agent call carries the batch's size: `light` → `model: "sonnet"`, `effort: "low"`; `normal` → no model or
  effort (the committer's frontmatter holds: sonnet, medium); `heavy` → `model: "opus"`, `effort: "high"`;
  `models.committer.<size>` in `ai/kit/config.json` replaces any field of that tier (applied after `maxSize` clamps).
  Never `xhigh` or `max` automatically. `maxSize` (args, from `ai/kit/config.json` `committer.maxSize`) clamps every
  committer call down to it. A fix in the workflow runs at `heavy` when a CONFIRMED finding is `dataRule` (the code
  already broke a settled rule, so the fix repairs correctness rather than reads the rule anew). Otherwise each file
  a finding names takes the size of the batch whose commit holds it (partial included), else of a batch with no
  commit whose brief names it, else `normal`, and the fix runs at the highest of these: never at the heaviest batch
  of the job for that alone. Its second fix runs one tier up, nothing above `heavy`; the clamp applies last. The
  main-session coordinator passes the same model and effort on the first launch
  of each batch's committer, at its size. A fix there goes by SendMessage,
  which cannot change model or effort, so it runs at the batch's own size: fix escalation is the workflow's, where
  each fix is a fresh agent. `/ai-kit:continuous` retries keep the size: a retry runs only an agent that died, and
  its fixes escalate as above.
- The brief (`docs/handoffs.md` §Per batch): the batch (what to change, where, the decisions and requirements it
  follows), its Done when checks (the summary's checks this batch must meet), its `risks` and the plan
  review's findings for it (§Plan review), its verify commands (not what CLAUDE.md
  says the pre-commit runs), the request's job id (`shared-checkout.md` §Jobs; one for the whole plan), the batch id
  for its `Batch: <id>` trailer (§Plan file; a fix commit has none), the later batches' ids and titles (planned work
  is a note, not a blocker) and anything the coordinator already found (`path:start-end`), so the subagent does not
  search for it again.
- It returns only hash, files, choices it made and open items. An owner decision it hits comes back unanswered for
  the main session to ask.
- One commit subagent edits the repo at a time. The main session keeps talking with the user but does not edit the
  repo while one runs.
- When it returns, launch the next batch's commit subagent; review waits for the job's last commit. One background
  reviewer reads the whole job, not one per commit. A job whose commits change no code line (only moved blocks,
  comments, docs or `ai/usage`) gets no reviewer (`scripts/review-needed.sh <hash>` prints `skip` for such a commit,
  as the run-plan workflow calls it). Reviewer brief: the user's request in their words, the batches' ids and titles,
  the batches' CONFIRMED plan review findings as items it owes beyond Done when, read
  `git diff <first commit>^..<last commit> -- <the job's files> ':(exclude)ai/usage'`, not the work tree, only the
  hunks of this job's commits (another session may commit in between); pass every batch's Done when
  checks; name each item the main session added beyond the user's request, `also in scope: <item> (coordinator)`.
  A visual batch's checks are marked as visual checks: the reviewer reads each screenshot they name first, and a
  missing one, or one that does not show what the check says, is CONFIRMED.
- CONFIRMED fixes go back to the subagent of the commit they concern by SendMessage (it holds the context;
  summary `commit: fix <batch>`; "review" appears nowhere in the summary, <batch> included) once no commit subagent
  runs, then the one re-check. The workflow cannot message an agent again: a fresh committer gets the commit and
  its findings and makes one fix commit for the job, `fix: review findings of <job>`. The re-check, by the same
  reviewer (SendMessage) or a fresh one in the workflow, reads the fix commit only, with the findings and the Done
  when checks; when a finding was about data or rule correctness, a fresh reviewer reviews the whole job range
  again with the first review's brief (request, `also in scope`, Done when) and its findings. A fresh fix committer
  gets the findings, every batch's brief and Done when (no later batches: the plan is committed). In the workflow,
  CONFIRMED findings that re-check leaves get one more fix and re-check, unless an owner decision is open; what is
  left then goes under Open.
- The coordinator reads only what it needs to route a batch: `grep -n` and line ranges in a large doc
  (`ai/decisions.md`), never the whole file, and no code beyond what a brief must point at; the subagents read the
  code. Its context is re-read on every batch's notification, so all it reads is paid once per batch after it.
  A browser check or a broad search goes to a subagent, as in any session (skill ai-kit:delegate, heavy reads).
- The plan waits for the owner's go only when an owner decision is open; otherwise show the plan and go on. Every
  planned commit then runs to the end in one run with one report: never stop between commits to ask whether to
  continue; stop early only for an owner decision or a blocker.
- After the last batch, before the final report: close the plan per §Plan file and name that commit under Git.
- Exception: commits that share too much context to hand over (one large refactor) → say so and run in the main
  session.
