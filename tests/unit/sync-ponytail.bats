#!/usr/bin/env bats
bats_require_minimum_version 1.5.0

# Unit tests for scripts/sync-ponytail.sh (no network).
#
# agents/reviewer-ponytail.md is generated from vendor/ponytail/. The first
# test is the drift detector: it fails if someone edits the agent or the
# vendor files without re-running `scripts/sync-ponytail.sh build`. Tests that
# write work on a copy of scripts/, vendor/ and agents/ in $BATS_TEST_TMPDIR,
# never on the real checkout.
#
# Run: bats tests/unit/sync-ponytail.bats

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SCRIPT="$ROOT/scripts/sync-ponytail.sh"
AGENT="$ROOT/agents/reviewer-ponytail.md"

copy_repo() {
  COPY="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$COPY"
  cp -R "$ROOT/scripts" "$ROOT/vendor" "$ROOT/agents" "$COPY/"
}

@test "sync-ponytail --check passes against the committed files" {
  run "$SCRIPT" --check
  [ "$status" -eq 0 ]
}

@test "sync-ponytail --check fails on a hand-edited agent, writes nothing; build restores it" {
  copy_repo
  printf 'hand edit\n' >>"$COPY/agents/reviewer-ponytail.md"
  before="$(cat "$COPY/agents/reviewer-ponytail.md")"

  run "$COPY/scripts/sync-ponytail.sh" --check
  [ "$status" -eq 1 ]
  [[ "$output" == *"reviewer-ponytail.md"* ]]
  [ "$(cat "$COPY/agents/reviewer-ponytail.md")" = "$before" ]

  run "$COPY/scripts/sync-ponytail.sh" build
  [ "$status" -eq 0 ]
  run "$COPY/scripts/sync-ponytail.sh" --check
  [ "$status" -eq 0 ]
  cmp "$COPY/agents/reviewer-ponytail.md" "$AGENT"
}

@test "sync-ponytail --check fails when a vendor file changes" {
  copy_repo
  printf 'new upstream line\n' >>"$COPY/vendor/ponytail/ponytail-review.md"
  run "$COPY/scripts/sync-ponytail.sh" --check
  [ "$status" -eq 1 ]
}

@test "sync-ponytail build refuses a SOURCE with an invalid commit and keeps the agent" {
  copy_repo
  printf 'tag=v5.4.0\ncommit=$(id)\n' >"$COPY/vendor/ponytail/SOURCE"
  run "$COPY/scripts/sync-ponytail.sh" build
  [ "$status" -eq 1 ]
  cmp "$COPY/agents/reviewer-ponytail.md" "$AGENT"
}

@test "sync-ponytail fetch rejects bad tags with exit 2 before any network" {
  copy_repo
  # Stub git and curl first on PATH: any network attempt leaves a marker.
  bin="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$bin"
  for tool in git curl; do
    printf '#!/bin/sh\ntouch "%s/network"\nexit 99\n' "$BATS_TEST_TMPDIR" >"$bin/$tool"
    chmod +x "$bin/$tool"
  done
  for tag in latest 'v5.4.0;rm -rf /' '$(id)' '' 'v5' 'v5.4.0.1' "$(printf 'v5.4.0\nv1.0')"; do
    run env PATH="$bin:$PATH" "$COPY/scripts/sync-ponytail.sh" fetch "$tag"
    [ "$status" -eq 2 ]
  done
  [ ! -e "$BATS_TEST_TMPDIR/network" ]
  diff -r "$ROOT/vendor" "$COPY/vendor"
}

@test "generated agent: frontmatter, verbatim upstream text, council overrides" {
  awk 'NR==1 && $0=="---" {f=1; next} f && $0=="---" {exit} f' "$AGENT" >"$BATS_TEST_TMPDIR/fm"
  grep -qx 'name: reviewer-ponytail' "$BATS_TEST_TMPDIR/fm"
  grep -qx 'maxTurns: 100' "$BATS_TEST_TMPDIR/fm"

  # The vendored file minus its frontmatter appears byte-for-byte in the agent.
  body="$(awk 'NR==1 && $0=="---" {f=1; next} f {if ($0=="---") f=0; next} {print}' \
    "$ROOT/vendor/ponytail/ponytail-review.md")"
  [ -n "$body" ]
  [[ "$(cat "$AGENT")" == *"$body"* ]]

  tag="$(sed -n 's/^tag=//p' "$ROOT/vendor/ponytail/SOURCE")"
  grep -qF "## Upstream review prompt (Ponytail $tag, verbatim)" "$AGENT"
  grep -qF '## Council overrides (these win over the upstream text above)' "$AGENT"
  grep -qF 'Ignore the upstream rule that a `shortcut:`' "$AGENT"
  grep -qF '## PONYTAIL LEVEL' "$AGENT"
}
