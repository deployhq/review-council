#!/usr/bin/env bats
#
# agent-max-turns.bats — the native reviewer subagents' turn budget.
#
# The Agent tool has no turn-limit parameter, so the orchestrator cannot pass
# one: the `maxTurns` in each agent file's frontmatter is the budget the
# reviewer actually gets. It drifted once (frontmatter 30 vs a documented
# default of 100) and a reviewer stopped with no report. This guard keeps the
# frontmatter equal to the default `rc-config.sh` emits for
# settings.claude_max_turns, and keeps SKILL.md from claiming the orchestrator
# passes `maxTurns` through the Agent tool.

ROOT="${BATS_TEST_DIRNAME}/../.."

# The `maxTurns` value inside the frontmatter (between the first two `---`).
frontmatter_max_turns() {
  awk 'NR==1 && $0=="---" {inside=1; next}
       inside && $0=="---" {exit}
       inside && /^maxTurns:/ {sub(/^maxTurns:[[:space:]]*/, ""); print}' "$1"
}

default_claude_max_turns() {
  local cfg
  cfg="$(mktemp -d)"
  env -u RC_CLAUDE_MAX_TURNS "$ROOT/scripts/rc-config.sh" "$cfg" 2>/dev/null \
    | sed -n 's/^settings\.claude_max_turns=//p'
  rm -rf "$cfg"
}

@test "agent-max-turns: the config default is a positive integer" {
  d="$(default_claude_max_turns)"
  [[ "$d" =~ ^[1-9][0-9]*$ ]] || false
}

@test "agent-max-turns: reviewer-claude frontmatter maxTurns equals the claude_max_turns default" {
  [ "$(frontmatter_max_turns "$ROOT/agents/reviewer-claude.md")" = "$(default_claude_max_turns)" ]
}

@test "agent-max-turns: reviewer-security frontmatter maxTurns equals the claude_max_turns default" {
  [ "$(frontmatter_max_turns "$ROOT/agents/reviewer-security.md")" = "$(default_claude_max_turns)" ]
}

@test "agent-max-turns: SKILL.md does not tell the orchestrator to pass maxTurns to the Agent tool" {
  ! grep -qF 'to the Agent tool as `maxTurns`' "$ROOT/skills/run/SKILL.md"
}
