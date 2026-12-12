# Plan read-guard-plan-scope

goal: the request in the block below, one commit per batch.
job: `2026-12-12-read-guard-plan-scope`
status: the commits of this job, by their Batch trailer (`plan.mjs status`); never edited here.

```json
{
  "job": "2026-12-12-read-guard-plan-scope",
  "request": {
    "lines": [
      "ใช้มาสักพักแล้วนะ วิเคราะห์หน่อย → แล้วต้องแก้อะไรบ้างล่ะ ขอแผนที่มันจะครบเลยสิ → ได้ รันเลย (usage analysis ",
      "2.62→2.65: main-session reads are the largest cost driver, commit-msg.plan refusals tripled; fix both)"
    ]
  },
  "base": "4324bcb0b517050503ff864ce08ead4fca3b30aa",
  "batches": [
    {
      "id": "read-guard",
      "title": "handoff-nudge.sh blocks the main session's reads past handoff.block_reads per prompt",
      "size": "normal",
      "brief": {
        "lines": [
          "Usage (kit 2.65.0, all projects): the coordinator role is 46% of cost; the main session ran grep 675, sed ",
          "555, cat 227 itself vs 37 explorer launches; the advisory read nudge fired 200 times and was ignored. Turn ",
          "it into a hard block.\n\nChange hooks/handoff-nudge.sh:\n- Factor the read/search classifier ",
          "(hooks/handoff-nudge.sh:21-30: Read, Grep, Glob, or Bash starting with ",
          "grep|rg|find|awk|nl|ls|wc|head|tail|sed -n|plain cat|git grep/show/log/diff/blame after optional cd/env) ",
          "into a function used by both modes.\n- New mode: when called with argument `guard` (PreToolUse), for the ",
          "main session only (no .agent_id; subagents exit 0 as hooks/go-guard.sh:27 does): read the same per-prompt ",
          "count file $rdir/$session.reads (hooks/handoff-nudge.sh:38-42, one byte per read, reset on ",
          "UserPromptSubmit). If handoff.block_reads (new key, default 12; 0 = off; read with kit_conf like line 83) ",
          "> 0 and count >= block_reads and context_used >= handoff.reads_from (lines 46-51, 91), block: message to ",
          "stderr, exit 2 (pattern hooks/go-guard.sh:106-109, hooks/agent-model-guard.sh:28-36). The message starts ",
          "so it is unique and stable, e.g. `<count> reads or searches by the main session in this prompt ",
          "(handoff.block_reads <n>): send the rest of this search to an ai-kit:explorer subagent ...`, names the ",
          "debugging escape and that handoff.block_reads 0 turns the guard off. The PostToolUse counting stays where ",
          "it is, so the guard sees reads already done (the 13th read is blocked, the 12th passes).\n- Escape: a line ",
          "starting `ดีบักกับผู้ใช้:` or `Debugging with user:` in a visible assistant text of the main session since ",
          "the last user prompt lets reads pass for the rest of that prompt. Reuse the way hooks/go-guard.sh reads ",
          "assistant text since the prompt (go-guard.sh around line 98, the `ข้ามสรุป:`/`Skip summary:` regex). Once ",
          "seen, remember it with a marker under $reads.* so later calls do not rescan (the UserPromptSubmit rm at ",
          "line 42 clears it).\n- Keep the PostToolUse note text's phrase `reads or searches since the last prompt in ",
          "the main session` unchanged (scripts/lib/hook-events.mjs:32-37 anchors on it); append that the guard ",
          "blocks at handoff.block_reads.\n- Update the header comment (lines 1-9) for the new mode.\n\n",
          "hooks/hooks.json: add a PreToolUse entry, matcher `Bash|Read|Grep|Glob`, command ",
          "`\"${CLAUDE_PLUGIN_ROOT}/hooks/handoff-nudge.sh\" guard`, timeout 10, next to the existing PreToolUse ",
          "entries (hooks/hooks.json:29-92). The existing PostToolUse (118-127) and UserPromptSubmit (187-197) ",
          "entries stay.\n\nscripts/lib/hook-events.mjs: add rows so usage counts them: `handoff.read-block` (file ",
          "hooks/handoff-nudge.sh, src \"pre\", anchor = the stable opening of the block message; a PreToolUse block ",
          "is counted at line ~175 when the tool result starts with `PreToolUse:` and matches) and ",
          "`handoff.read-escape` (kind phrase, like the rows at 56-65, matching the escape line). An anchor must ",
          "match text in its file (header comment of hook-events.mjs lines 1-2).\n\nThe hook must stay bash 3.2 ",
          "compatible (macOS: no associative arrays), set -euo pipefail safe, and exit 0 silently without jq or ",
          "outside a kit project (kit_enabled)."
        ]
      },
      "accept": [
        {
          "lines": [
            "In the main session the 13th read or search of one prompt is blocked (exit 2, message names ",
            "ai-kit:explorer, the escape line and handoff.block_reads 0); the 12th passes"
          ]
        },
        "A subagent (agent_id set) is never blocked by the guard",
        {
          "lines": [
            "After a visible assistant line starting `ดีบักกับผู้ใช้:` or `Debugging with user:` in this prompt, ",
            "reads pass; a new user prompt resets the count and the escape"
          ]
        },
        {
          "lines": [
            "handoff.block_reads 0 turns the block off; the PostToolUse note still fires every handoff.max_reads and ",
            "keeps its anchored phrase"
          ]
        },
        "hooks/hooks.json parses and has the PreToolUse Bash|Read|Grep|Glob entry calling handoff-nudge.sh guard",
        "hook-events.mjs has handoff.read-block (pre) and handoff.read-escape rows whose anchors occur in their files"
      ],
      "risks": [
        {
          "lines": [
            "Parallel tool calls run the guard at once: the count file is append-only bytes, the guard only reads it; ",
            "a race lets one extra read through, accepted"
          ]
        },
        {
          "lines": [
            "A Bash command that is not a read (build, git commit) must never be blocked: only the shared classifier ",
            "decides"
          ]
        },
        {
          "lines": [
            "The transcript scan for the escape on every read could be slow on a long transcript: tail only, and a ",
            "marker once found"
          ]
        },
        "Changing the PostToolUse note text breaks the handoff.read-count usage anchor: keep the anchored phrase",
        "bash 3.2 / set -u: unset vars and arrays break on macOS"
      ],
      "verify": [
        "bash -n hooks/handoff-nudge.sh",
        "jq empty hooks/hooks.json",
        "node --check scripts/lib/hook-events.mjs"
      ],
      "waitsFor": [],
      "alsoInScope": [
        "hooks/handoff-nudge.sh",
        "hooks/hooks.json",
        "scripts/lib/hook-events.mjs"
      ]
    },
    {
      "id": "read-guard-docs",
      "title": "document handoff.block_reads and the read guard",
      "size": "light",
      "brief": {
        "lines": [
          "Document the read guard built in batch read-guard (handoff-nudge.sh guard mode, PreToolUse ",
          "Bash|Read|Grep|Glob; main session only; blocks the read after handoff.block_reads reads or searches in one ",
          "prompt, default 12, 0 = off; escape: a visible line starting `ดีบักกับผู้ใช้:` or `Debugging with user:` ",
          "lets reads pass for the rest of the prompt). Read the batch's commit for the exact message and behavior.\n",
          "- templates/ai-kit-project/config.json:15: add \"block_reads\": 12 to the handoff object.\n- README.md:58: ",
          "the config row lists handoff.block_reads.\n- docs/hooks.md:39-46: the handoff-nudge bullet: drop \"It ",
          "never blocks\", describe the guard and its default; the context notes still never block or stop a plan.\n- ",
          "docs/spec.md:42 (hook table row: \"notes only, never blocks\"), :189 (state-file row for .reads: now also ",
          "the escape marker), :228 (\"adds notes when context or reads grow\"): update.\n- ",
          "skills/delegate/SKILL.md:19-32: \"Heavy reads go to a subagent (hook-nudged)\" → hook-guarded ",
          "(handoff.block_reads); the debugging-with-the-user sentence names the escape line.\n- CLAUDE.core.md:86: ",
          "the \"past about three reads goes to ai-kit:explorer\" line notes the hook blocks at handoff.block_reads.\n",
          "Keep each doc's existing style; edits only, no restyle. CHANGELOG is batch plan-scope-docs's."
        ]
      },
      "accept": [
        {
          "lines": [
            "templates config, README config row, docs/hooks.md, docs/spec.md rows, skills/delegate and ",
            "CLAUDE.core.md describe handoff.block_reads (default 12, 0 off) and the escape line, and none still says ",
            "the read nudge never blocks"
          ]
        },
        "templates/ai-kit-project/config.json parses"
      ],
      "risks": [
        "A doc claims behavior the hook does not have: read the read-guard commit before writing",
        "none else: docs-only"
      ],
      "verify": [
        "jq empty templates/ai-kit-project/config.json"
      ],
      "waitsFor": [
        "read-guard"
      ],
      "alsoInScope": [
        "templates/ai-kit-project/config.json",
        "README.md",
        "docs/hooks.md",
        "docs/spec.md",
        "skills/delegate/SKILL.md",
        "CLAUDE.core.md"
      ]
    },
    {
      "id": "plan-scope-docs",
      "title": "committer and plan writer learn the commit-msg plan-scope rule; release 2.67.0",
      "size": "light",
      "brief": {
        "lines": [
          "Usage: commit-msg.plan refusals were 91 of 172 on kit 2.65 (refusals/commit 0.11 → 0.33). The rule ",
          "(githooks/commit-msg:28-41, added in c17e69b) refuses a commit whose staged non-.md paths are outside the ",
          "plan's scope; scope = path-like tokens in each batch's brief/accept/risks/alsoInScope plus files of ",
          "earlier commits of the job (scripts/plan.mjs:245-285); escape ALLOW_OUTSIDE_PLAN=1 (documented only at ",
          "docs/shared-checkout.md:43-45 and docs/spec.md:50). agents/committer.md never mentions it.\n- ",
          "agents/committer.md, near the staging and trailer rules (68-80): stage only files the brief or plan names; ",
          "a file the batch truly needs that the plan does not name (a lockfile, generated output, config) → commit ",
          "it with ALLOW_OUTSIDE_PLAN=1 and list it under Open/notes; another session's file → never stage it.\n- ",
          "docs/plan-batching.md (§Plan file or §Before the first edit, step 3/5): every file a batch will touch goes ",
          "in its brief or alsoInScope, lockfiles, config and generated files included, since githooks/commit-msg ",
          "refuses staged non-.md paths the plan does not name.\n- .claude-plugin/plugin.json: version 2.66.0 → ",
          "2.67.0.\n- CHANGELOG.md: a `## 2.67.0` section on top in the file's form (intro paragraph + bullets): the ",
          "read guard (handoff.block_reads, default 12, escape line, usage rows handoff.read-block/read-escape), why ",
          "(2.65 coordinator 46% of cost, nudge fired 200 times), and the plan-scope guidance (commit-msg.plan 91 of ",
          "172 refusals)."
        ]
      },
      "accept": [
        "agents/committer.md tells the committer the plan-scope rule and ALLOW_OUTSIDE_PLAN=1 with reporting it",
        "docs/plan-batching.md tells the plan writer to name every touched file, lockfiles and config included",
        ".claude-plugin/plugin.json version is 2.67.0 and parses",
        "CHANGELOG.md has a 2.67.0 section covering the read guard and the plan-scope guidance"
      ],
      "risks": [
        "Version bump collides with another session's release: check plugin.json is still 2.66.0 before bumping",
        "none else: docs and one version value"
      ],
      "verify": [
        "jq empty .claude-plugin/plugin.json"
      ],
      "waitsFor": [
        "read-guard",
        "read-guard-docs"
      ],
      "alsoInScope": [
        "agents/committer.md",
        "docs/plan-batching.md",
        ".claude-plugin/plugin.json",
        "CHANGELOG.md"
      ]
    }
  ]
}
```
