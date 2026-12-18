# Fixture: `ponytail`

Tier-2 fixture. See `tests/run-fixtures.sh` (header) for how/when to run this —
LOCAL / on-demand only, never CI.

## What it exercises

`repo/.review-council/config.yml` sets `signals.ponytail.enabled: true`, so
the `reviewer-ponytail` subagent joins Round 1 as a **signal origin**
(`rules/orchestration.md` → "The signal-origin rule"). Google and Perplexity
are off (when `yq` is installed), so Codex, from its CLI or MCP tool, is
usually the only non-Claude reviewer. The harness
reviews `repo/src/` in one run; it holds two scenarios:

- **(a) Ponytail-only lean finding.** `src/posts.py::post_url` hand-rolls the
  same slug logic `src/text.py::slugify` already has. It is correct code, so
  the natives have no bug to report; Ponytail should flag "reuse
  `text.slugify`". Expected: the finding appears under
  `### Extra signals (Ponytail)`, its ledger row has `section: "extra-signals"`
  and origin `ponytail:Claude(non-distinct)`, and it is not in the Critical /
  Important / Suggestions lists.
- **(b) A real bug raised by Ponytail and a native.** `src/invoice.py::total_cents`
  starts its loop at 1, so the first invoice line is never billed. Ponytail
  and the native reviewers should all raise it. Expected: it is in the main
  lists (a native raised it), its ledger origins include
  `ponytail:Claude(non-distinct)`, and Ponytail adds no corroboration — its
  badge comes from the native evidence alone (Ponytail + Codex is a
  Codex-only finding, never `[cross-reviewed]` because of Ponytail).

Ponytail is never a roster member: it is not in the `[N] reviewers available`
count and never lifts single-reviewer mode.

## How to point the review at it

Point `/review-council:run` at `repo/src` with CWD set to `repo/` so
`.review-council/config.yml` resolves relative to the target repo. Without
mikefarah `yq` the reader ignores config files, so the harness then sets
`RC_PONYTAIL=true` for this run instead (same effect, via the env override).

## Assertions (what `run-fixtures.sh` checks)

**Hard (marker-based):**
- The echoed config line `signal.ponytail.enabled=true`.
- The announce line `ponytail (Claude, signal) → this session, no new egress`.
- The lens-map row `reviewer-ponytail — no lens (signal)` (Ponytail takes no
  lens and no overlay).
- Ponytail is not counted: no `reviewers available:` line names `ponytail`.
- When the `reviewers available:` list (before `Skipped:`) names no
  other-family reviewer (Codex, Google, Perplexity): `single-reviewer mode` is
  still announced (Ponytail must not lift it).

**Soft / best-effort (LLM-variable):**
- `Extra signals (Ponytail)` section mentions `slugify` / `post_url` (a).
- The ledger shows `ponytail:Claude(non-distinct)` (a, b).
- The `total_cents` / `invoice.py` bug lands in the Critical or Important
  section (b).
- In that same Claude-only case, no finding line carries `[cross-reviewed]` — every
  origin is Claude-family, so a `[cross-reviewed]` badge there means Ponytail
  was counted as a second family (b).
