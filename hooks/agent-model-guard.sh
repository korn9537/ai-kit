#!/usr/bin/env bash
# PreToolUse guard (Agent|Task): a general-purpose subagent (subagent_type general-purpose, claude or missing) or an
# Explore without a model inherits the main session's model (opus), so the launch is blocked until it passes model
# "sonnet". Other typed agents (ai-kit:*, Plan, ...) and fork pass: they have their own model or inherit by design.
set -euo pipefail
command -v jq >/dev/null 2>&1 || exit 0
. "$(dirname "$0")/lib.sh"
kit_enabled || exit 0
input="$(cat)"
tool="$(jq -r '.tool_name // empty' <<<"$input" 2>/dev/null || true)"
[[ "$tool" == Agent || "$tool" == Task ]] || exit 0
jq -e '.tool_input | (.subagent_type // "") as $t | ((.model // "") | tostring) as $m
  | ($t == "" or $t == "general-purpose" or $t == "claude" or $t == "Explore") and $m == ""' <<<"$input" >/dev/null 2>&1 || exit 0

sov="$(kit_model_override subagent sonnet)"
if [[ -n "$sov" ]]; then
  gen="launch it again with the project's $sov (ai/kit/config.json models.subagent)"
else
  gen='launch it again with model "sonnet" (skill ai-kit:delegate, Agent model)'
fi
# a kit agent's fallback or override: the project's models entry when set, else the frontmatter values
fb=""
for a in change-reviewer business-analyst decider committer explorer doc-writer; do
  case "$a" in change-reviewer|business-analyst|decider) dm=opus ;; *) dm=sonnet ;; esac
  o="$(kit_model_override "$a" "$dm")"
  [[ -n "$o" ]] && fb+=" The project's models override for ai-kit:$a is $o: pass it on the call."
done
cat >&2 <<EOT
Blocked: a general-purpose or Explore subagent without a model inherits the main session's model (opus). A code search
(where the code is, what it does, the path from an entry point) goes to subagent_type "ai-kit:explorer", which runs on
sonnet from its frontmatter and needs no model. Anything else: $gen. A fallback for a kit agent passes that agent's
frontmatter model and effort: for ai-kit:change-reviewer, business-analyst or decider model "opus", effort "medium"; for
ai-kit:committer model "sonnet", effort "medium"; an explorer whose type is not loaded is an Explore with model "sonnet",
as is any other general-purpose or Explore subagent.$fb
EOT
exit 2
