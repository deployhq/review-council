#!/usr/bin/env bats
#
# agent-max-turns.bats — the native reviewer subagents' turn budget.
#
# The Agent tool has no turn-limit parameter, so the orchestrator cannot pass
# one: the `maxTurns` in each agent file's frontmatter is the budget the
# reviewer actually gets. It drifted once (frontmatter 30 vs a documented
# budget of 100) and a reviewer stopped with no report. This guard pins the
# frontmatter at the documented 100, keeps SKILL.md from claiming the
# orchestrator passes `maxTurns` through the Agent tool, and keeps the docs
# from tying the native budget to settings.claude_max_turns (which only sets
# the default for `claude`-harness custom seats).

ROOT="${BATS_TEST_DIRNAME}/../.."

# The `maxTurns` value inside the frontmatter (between the first two `---`).
frontmatter_max_turns() {
  awk 'NR==1 && $0=="---" {inside=1; next}
       inside && $0=="---" {exit}
       inside && /^maxTurns:/ {sub(/^maxTurns:[[:space:]]*/, ""); print}' "$1"
}

EXPECTED_MAX_TURNS=100

@test "agent-max-turns: reviewer-claude frontmatter maxTurns is the documented 100" {
  [ "$(frontmatter_max_turns "$ROOT/agents/reviewer-claude.md")" = "$EXPECTED_MAX_TURNS" ]
}

@test "agent-max-turns: reviewer-security frontmatter maxTurns is the documented 100" {
  [ "$(frontmatter_max_turns "$ROOT/agents/reviewer-security.md")" = "$EXPECTED_MAX_TURNS" ]
}

@test "agent-max-turns: SKILL.md does not tell the orchestrator to pass maxTurns to the Agent tool" {
  ! grep -qF 'to the Agent tool as `maxTurns`' "$ROOT/skills/run/SKILL.md"
}

@test "agent-max-turns: the docs do not tie the native reviewers' maxTurns to settings.claude_max_turns" {
  ! grep -qF '`maxTurns` (`settings.claude_max_turns`)' "$ROOT/skills/run/SKILL.md" "$ROOT/rules/orchestration.md"
}
