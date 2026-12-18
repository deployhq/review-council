# Review Council

<!-- rc:description:start -->
Multi-agent code review for Claude Code. Multiple AI models review your PR, code, or plan independently; a cross-family refutation pass and an active judge then distill the findings into a curated, severity-ranked list of what actually needs changing.
<!-- rc:description:end -->

**Code review from a council of AI models, not just one.** Claude and any other models you add (Codex, Perplexity, Qwen, Kimi…) review your pull request independently. Their findings are then checked against the code by a model from another family: Claude, Codex or Google. A judge keeps what survives, ranked Critical, Important or Suggestion: fewer false positives, and nothing important buried. It runs in GitHub Actions when a PR is opened or marked ready, or locally as a Claude Code plugin, where it can also review a plan or a single file and use local models such as Ollama. Free and open source, MIT.

## What it looks like on a pull request

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/pr-review-dark.png">
  <img alt="A Review Council inline comment on a pull request (illustrative)" src="docs/images/pr-review-light.png" width="452">
</picture>

Findings that can be placed on a line of the PR's diff land there as inline comments; the rest are listed in the review summary. Illustrative:

> **🟠 Important** · `[cross-reviewed]` · found by claude, codex, security
>
> **Webhook signature is compared with `===`, which leaks timing**
>
> `verifySignature()` in `src/webhooks/verify-signature.ts` compares the HMAC with `===`, which stops at the first differing character.
>
> **Why it matters:** an attacker who can send many requests can recover a valid signature byte by byte and forge payment events.
>
> **Fix:** compare the decoded buffers with `crypto.timingSafeEqual()` after a length check.
>
> <details><summary>🤖 Prompt for AI agents</summary>A ready-to-paste prompt for your coding agent.</details>

The loop, with no one re-reading the whole PR:

1. **Review.** A PR is opened (or someone comments `/review-council`). The council posts one review: a summary plus inline comments on the diff.
2. **Request changes.** If there is a Critical or Important finding, the review requests changes. Whether that blocks the merge is up to your branch protection.
3. **Push a fix.** While the review still requests changes, each push runs a cheap **recheck** of the open comments only (or comment `/review-council recheck`).
4. **Looks fixed.** A fixed comment gets a "**Looks fixed** at `<sha>`" reply with a short reason.
5. **Block lifted.** When no Critical or Important comment is left open, the bot dismisses its own request for changes (on a protected branch that limits who can dismiss reviews, a person may have to; see [What gets posted](docs/github-action.md#what-gets-posted)).

<a id="github-actions"></a>

## Add it to your repo in a few minutes

**1. Add the secrets** (Settings → Secrets and variables → Actions):

- **One Claude credential:** `ANTHROPIC_API_KEY` (pay per token) *or* `CLAUDE_CODE_OAUTH_TOKEN` (a Claude subscription, from `claude setup-token`). Never both.
- **One Codex credential (recommended):** `OPENAI_API_KEY`, `CODEX_ACCESS_TOKEN` (ChatGPT Enterprise), or `OPENROUTER_API_KEY` with Codex on OpenRouter (below). Use one. Codex is what makes it a council: with Claude alone, findings are not cross-checked by a second model family.

**2. Add `.github/workflows/review-council.yml`:**

```yaml
name: Review Council

on:
  issue_comment:                  # `/review-council` and `/review-council recheck` comments
    types: [created]
  pull_request:                   # review when a PR is ready; recheck on push
    types: [opened, ready_for_review, synchronize]

# The review job gets exactly this grant, so grant no more than this.
permissions:
  contents: read
  pull-requests: write
  issues: write

jobs:
  review:
    # Keep the ref here and plugin_ref the same (a commit SHA to pin).
    uses: deployhq/review-council/.github/workflows/review-council.yml@main
    with:
      plugin_ref: main
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
      # CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}  # instead of the API key
      OPENAI_API_KEY: ${{ secrets.OPENAI_API_KEY }}
      # CODEX_ACCESS_TOKEN: ${{ secrets.CODEX_ACCESS_TOKEN }}  # instead of OPENAI_API_KEY: ChatGPT Enterprise
```

To run Codex on OpenRouter instead of OpenAI, replace the `OPENAI_API_KEY` line and use an OpenAI GPT model ID (`openai/gpt-…`):

```yaml
    with:
      plugin_ref: main
      codex_provider: openrouter
      codex_model: openai/gpt-6-luna
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
      OPENROUTER_API_KEY: ${{ secrets.OPENROUTER_API_KEY }}
```

Codex can't send OpenRouter's `data_collection: deny`, so in your OpenRouter privacy settings allow only providers that don't train on or store prompts ([details](docs/github-action.md#codex-on-openrouter)).

**3. Merge it to your default branch**, then comment `/review-council` on an open PR. GitHub only runs comment-triggered workflows from the default branch.

Drafts and fork PRs are skipped. Inputs, models, Perplexity, custom seats, posting as your own bot and the security model are in the **[GitHub Actions guide](docs/github-action.md)**. The full commented caller is in [`examples/github-action/`](examples/github-action/).

## Use it locally

Review Council is also a Claude Code plugin. Locally it reviews more than pull requests: point it at an implementation plan, a design doc or a single file, and catch the wrong approach before anyone builds it. It prints a report and posts nothing unless you turn posting on and confirm.

```bash
/plugin marketplace add deployhq/review-council
/plugin install review-council

/review-council:setup              # which reviewers are available
/review-council:run                # auto-detect: current PR, then staged, then unstaged changes
/review-council:run 42             # review PR #42
/review-council:run src/auth.ts    # review a source file
/review-council:run docs/plan.md   # review a plan or document
```

To have findings double-checked you need a reviewer from another family that can read the repo: the [Codex CLI](https://github.com/openai/codex), or the Antigravity (`agy`) or Gemini CLI. Perplexity and custom seats add findings but don't verify Claude's. Providers are detected at runtime, and it works with zero configuration. See [Setup](docs/reference.md#setup) for prerequisites and options.

## How it works

```mermaid
flowchart LR
    S["Static scan"] --> R["Reviewers<br/>(independent)"] --> V["Refutation pass<br/>(different family)"] --> J["Judge"] --> O["Report or<br/>PR review"]
```

- **Static scan first.** gitleaks, trufflehog, osv-scanner, semgrep and other installed scanners run on the diff. Secrets and known CVEs go straight to the report; lint signals become context for the reviewers.
- **Independent reviewers.** Claude, the always-on Security reviewer, Codex and any others review in parallel, each with its own lens. None sees another's output, so none anchors on it.
- **Refutation pass.** Findings only one model family raised, most severe first (up to 12 by default), go to a fresh model from a different family. It sees the code but not the other reviewers' output, and returns UPHELD, REFUTED or INCONCLUSIVE. This pass drops only refuted findings; the rest stay, badged by how well they were checked.
- **Judge.** One judge deduplicates across models, recalibrates severity and badges each finding: `[cross-reviewed]` (two families, or upheld), `[unverified]`, `[verified]` (a secret or CVE found by the scanners, or a scanner hit a reviewer confirmed), and [two more](docs/reference.md#verification--badges).
- **Optional: Ponytail.** Turn on one more Claude pass that runs the [Ponytail](https://github.com/DietrichGebert/ponytail) lean-review prompt (by Dietrich Gebert, MIT; vendored verbatim at a pinned release, and upstream updates arrive as PRs a person merges): code to delete, reuse, a stdlib or native option, YAGNI, things to merge or split. Its findings are hints only, listed under "Extra signals (Ponytail)": never counted as a reviewer, never posted inline. There are two kinds of extra signal: Ponytail, and custom seats with `role: signal`. Enable it with `signals: { ponytail: { enabled: true } }` in `.review-council/config.yml` or `config.local.yml`, or `RC_PONYTAIL=true`. `signals.ponytail.level` (`RC_PONYTAIL_LEVEL`) sets how hard it pushes: `lite` (lean findings only as suggestions), `full` (default) or `ultra` (also questions parts of the change the stated need does not justify). Cost: one more Claude subagent per run, in the same session, with no new data egress.
- **Learns from your triage.** Locally, the findings you skip can become entries in a committed `learnings.md`, so the same false positive is not raised twice. CI reads that file but never writes it.

## Why a council

- **Many models, one curated review.** Different model families catch different bugs. Each reviews independently, then the judge merges and ranks everything into one list.
- **Findings are challenged before you see them.** The refutation pass is the noise filter, and the badges tell you how much to trust what is left.
- **It lives in your pull requests.** Inline comments with a severity, a badge, who found it, why it matters, the fix and a prompt for your coding agent. Rechecks clear the block when the fixes land.
- **Your keys, your models.** Run Claude on an API key or a subscription, Codex on OpenAI or OpenRouter, and add Qwen, Kimi, GLM, DeepSeek or a local Ollama model as [custom reviewer seats](docs/reference.md#custom-reviewer-seats).

We run it on our own pull requests at DeployHQ, with Claude on a subscription token and Codex via OpenRouter.

## Cost, data and trust

- **Cost.** There is no paid tier. You pay your model providers directly, or run Claude on a subscription you already have. Rechecks only look at open comments, so they cost far less than a full review. There is no built-in spend cap, so use dedicated keys with spend limits.
- **Data.** The diff and file contents go to each model provider you enable. Posted findings go to GitHub. trufflehog's verified mode checks found secrets live against their provider; drop it from the tool list to opt out.
- **Trust.** In CI, fork PRs are skipped and only people with write access can comment `/review-council`. The run is Claude Code with a Bash tool and your API keys, and it reads the PR's code, title and body. It is told to treat that text as data, never instructions, but a prompt injection could still try to leak the keys. PRs opened by bots (Dependabot, Renovate, an agent's App) are reviewed too, and their text can come from outside your org: set `skip_bot_prs: true` to skip them. Use dedicated keys with spend limits, and rotate them if you suspect a leak. With the default token the run cannot push code. Details: [Security model](docs/github-action.md#security-model).

## Learn more

- [GitHub Actions guide](docs/github-action.md): setup, inputs, authentication, what gets posted, rechecks, security model, troubleshooting.
- [Reference](docs/reference.md): the full pipeline, [configuration and `RC_*` variables](docs/reference.md#configuration), [badges](docs/reference.md#verification--badges), [static analysis](docs/reference.md#static-analysis-phase-2-step-25), [learnings](docs/reference.md#learnings), [posting to PRs locally](docs/reference.md#posting-to-prs), [custom reviewer seats](docs/reference.md#custom-reviewer-seats), [architecture](docs/reference.md#architecture) and [adding reviewers](docs/reference.md#adding-new-reviewers-extensibility).
- [`rules/config.md`](rules/config.md): the full config schema.

Built and maintained by [DeployHQ](https://www.deployhq.com/free-tools/review-council).

## Contributing

1. Fork the repo
2. Create a feature branch
3. Test with `/review-council:run` on real PRs/code, and run `bats tests/unit/`
4. Submit a PR

## License

MIT - see [LICENSE](LICENSE).
