---
name: summarize
description: "ai-kit summary before any code change by the main session: when the business-analyst runs, the six summary items, waiting for the user's go (hooks/go-guard.sh enforces it), the skip line, where a kept choice is recorded. Load before the first edit of a change, and when the user asks for BA or how a business rule or data behaves today."
when_to_use: "Business rule = stage, SLA, permission, scope, calculation, or anything a user sees behave differently. Also when the user asks how something would work or be built, or answers a summary with a question, objection or correction."
user-invocable: false
---

The summary rule of the ai-kit working conventions (`${CLAUDE_PLUGIN_ROOT}/CLAUDE.core.md` keeps a pointer to it).

- **Summarize before every change and wait for the user's go.** Main session only: a subagent works from the brief
  the user approved. For a DB or business-rule change (business rule = stage, SLA, permission, scope, calculation,
  or anything a user sees behave differently), first run the read-only `ai-kit:business-analyst` agent and build the
  summary from its report. A request to check, verify or explain how a business rule or data behaves today runs the
  BA too, change or not: its answer decides the change that follows. Any other change is summarized by the main
  session without it. Items: 1. Goal (what the user wants, as understood, and the problem) · 2. Recommendation (one,
  with rejected alternatives and why) · 3. How (files/endpoints) · 4. Affects (screens, data, other modules) · 5.
  Standard it sets or follows · 6. Done when (checks a reviewer can confirm; the BA's section, if run). A small job
  keeps each item to a line. Item 6 is written `6. Done when`: the hook finds the summary by it.
- **Then end the turn** and edit no code, run no writing command and launch no committer until the user says to build.
  A question, objection or correction is no go: answer it, show the changed summary and wait again. The go is the
  user's own word, never put to the decider. `hooks/go-guard.sh` blocks a main-session change in a turn that answers
  no summary.
- **No summary needed**: the user's prompt says to go on without one (ทำเลย, go ahead, ไม่ต้องสรุป) or starts
  `/ai-kit:continuous` or `/ai-kit:run-plan` (they ask once at their start); the prompt names the exact change (file,
  text, value) and leaves nothing to choose; or it is a follow-up of a job the user approved in this session (a tweak
  iterated with the user watching, a fix the review asked for). For the last two, first write a line starting
  `ข้ามสรุป:` (or `Skip summary:` when the user writes English) with the reason, then make the change: the user sees
  it and can stop it; blocked right after it → call again once. Unsure → summarize. A BA request by the user is
  always run.
- A choice whose reasons must be kept → `ai/decisions.md` (or the decisions source `ai/kit/analysis-sources.md`
  names) with the default status, same commit.
