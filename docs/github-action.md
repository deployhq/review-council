# Run Review Council in GitHub Actions

Review Council can review your pull requests on its own, in GitHub Actions, with no human in the loop. It runs the same council as `/review-council:run` and posts **one review per run**: the summary as the review's text, and a comment on each line with a finding.

You call it as a **reusable workflow** from your own repo. Your repo's secrets pay for the models. Your repo's `GITHUB_TOKEN` posts the review.

There is one workflow to call, `review-council.yml`. Claude authenticates in one of three ways:

| Claude credential | You pass | Caller grants `id-token: write` |
|---|---|---|
| API key (default) | the `ANTHROPIC_API_KEY` secret | No |
| Subscription token | the `CLAUDE_CODE_OAUTH_TOKEN` secret | No |
| Federation (opt-in) | the `anthropic_*` federation inputs (no stored key) | Yes |

Pass exactly one. Everything else (inputs, optional secrets, behaviour) is the same for all three. See [Authenticate Claude](#authenticate-claude).

- [How it works](#how-it-works)
- [Set it up](#set-it-up)
- [Authenticate Claude](#authenticate-claude)
- [Configure it](#configure-it)
- [Example setups](#example-setups)
- [What gets posted](#what-gets-posted)
- [Security model](#security-model)
- [Troubleshooting](#troubleshooting)

## How it works

**When it runs.**

- **Automatically:** when a PR is **opened** (not as a draft), and when a draft is **marked ready for review**. A push never starts a full review, so a PR is normally reviewed once on its own. Each run costs a full review.
- **On request:** someone **comments `/review-council`** on a PR. The commenter must have write access (admin, maintain or write). The workflow reacts with 👀 so you know it started. Comment again after pushing fixes for a new full review.
- **Recheck:** `/review-council recheck` (or `check`; same access rule, same 👀) re-checks only the council's open comments against the current code. It is much cheaper than a review. See [Rechecks](#rechecks).
- **Recheck on push:** while a council review **requests changes**, each push runs a recheck (on by default; needs `synchronize` in your caller's triggers). Otherwise a push runs only the short `gate` job, with no model.

Either way, the PR must be open and not a draft. It never runs on PRs from forks. See [Fork PRs](#fork-prs).

**What it does.**

1. Checks out the PR's branch.
2. Installs Claude Code, the Review Council plugin (from a pinned ref), `yq`, and the Codex CLI if you gave it a Codex credential (an OpenAI key or a Codex access token), or a `harness: codex` seat needs it.
3. Runs headless Claude Code: `claude -p "/review-council:run <PR number>"`.
4. Posts each finding as an **inline comment** on its line of the diff, in one GitHub review. The review's text is the **summary**, including the findings that aren't on the diff. See [What gets posted](#what-gets-posted).
5. Appends the final report to the job summary.

**Which reviewers run.**

| Reviewer | Needs |
|---|---|
| Claude + the dedicated Security reviewer | One of `ANTHROPIC_API_KEY`, `CLAUDE_CODE_OAUTH_TOKEN`, or Anthropic federation. See [Authenticate Claude](#authenticate-claude). |
| Codex | One of `OPENAI_API_KEY` or `CODEX_ACCESS_TOKEN`. See [Codex on Enterprise seats](#codex-on-enterprise-seats). |
| Perplexity | `PERPLEXITY_API_KEY` |
| Custom seats (optional) | a seat in `config.yml`, approved in the workflow, plus its key. See [Custom seats in CI](#custom-seats-in-ci). |

Claude and Security are the same model family. With only Claude, the council runs in single-reviewer mode: findings are not cross-checked by a second family. **Add a Codex credential** (`OPENAI_API_KEY`, or `CODEX_ACCESS_TOKEN` on ChatGPT Enterprise) to get the real council: Codex reviews, and it double-checks the other reviewers' findings.

The Google slot (`agy` / `gemini`) is not set up in CI.

**Time and cost.** In our local test, a headless run on a tiny diff took about **3.5 minutes** and cost about **$3 on the Claude side**. Real PRs cost more: cost grows with the size of the diff and the number of reviewers. Codex, Perplexity and seat costs are billed separately by each provider. With a subscription token (Claude) or a Codex access token, usage counts against that plan's limits instead of per-token billing. The run is bounded by the existing caps (`run_budget_seconds`, per-reviewer timeouts, turn limits). There is no separate spend cap.

**Two jobs.** The reusable workflow has a `gate` job and a `review` job. `gate` does every check (event, draft, fork, commenter permission) and has no concurrency group, so any PR comment can start it without side effects. `review` runs only if `gate` passes (`needs: gate`).

**Concurrency.** One full review per PR: full reviews share a per-PR group with `cancel-in-progress`, so a new authorised full review (a second `/review-council`, or another `opened`/`ready_for_review`) cancels the older one. Rechecks have their own per-PR group: with several pushes in a row, the older recheck is cancelled and only the newest one runs. The two groups differ, so a push never cancels a full review, and a full review never cancels a recheck. A comment that fails the gate never reaches `review`, so it cannot cancel anything. A recheck cancelled while posting is safe: the next one carries on from what is on the PR.

**Reviewing your caller workflow.** On the PR that adds or changes your caller workflow, the reviewers are given Review Council's own workflow as reference, so they don't flag permissions or concurrency it already handles. Nothing is downloaded: the plugin uses the copy it ships with. Other reusable workflows your workflows call are not shown to reviewers.

**It can request changes, but never fails the check.** By default, when the review has a Critical or Important finding, it is posted as **request changes**; otherwise as a plain comment. Whether a "request changes" review blocks the merge depends on your branch protection rules. Set the `request_changes` input to `false` to post every review as a plain comment instead. See [Request changes or comment only](#request-changes-or-comment-only). The workflow itself never fails the check on findings. For a gate of your own, read the [state block](#the-hidden-state-block).

## Set it up

You need admin access to the repo, one Claude credential (an Anthropic API key, a subscription token, or, opt-in, a federation rule; see [Authenticate Claude](#authenticate-claude)), and (recommended) a Codex credential. The steps below use an API key.

### 1. Add the secrets

In your repo: **Settings → Secrets and variables → Actions → New repository secret**. Organization secrets work too.

Claude takes exactly one credential, and Codex at most one. The run fails early with a clear error if you pass two.

| Secret | Required | What it does |
|---|---|---|
| `ANTHROPIC_API_KEY` | one Claude credential is required | Runs Claude Code, the Claude reviewer and the Security reviewer. Pay per token. The default. |
| `CLAUDE_CODE_OAUTH_TOKEN` | one Claude credential is required | Same, but on a Claude subscription instead of the API. See [Subscription token](#subscription-token). |
| `OPENAI_API_KEY` | no (recommended) | Enables the Codex reviewer. The workflow passes it to Codex as `CODEX_API_KEY`, which is the variable Codex reads in non-interactive mode. Without a Codex credential, the Codex reviewer does not run, even if a `harness: codex` seat installs the Codex CLI. |
| `CODEX_ACCESS_TOKEN` | no | Enables the Codex reviewer on ChatGPT Enterprise plan usage instead of API billing. Use it or `OPENAI_API_KEY`, not both. See [Codex on Enterprise seats](#codex-on-enterprise-seats). |
| `OPENROUTER_API_KEY` | no | Key for a custom seat on OpenRouter, and for the Codex reviewer with `codex_provider: openrouter`. See [Codex on OpenRouter](#codex-on-openrouter). |
| `PERPLEXITY_API_KEY` | no | Enables the Perplexity reviewer. |
| `PR_BOT_TOKEN` | no | A GitHub token to post as your own App or bot instead of `github-actions[bot]`. See [Who posts](#who-posts). |

Use keys dedicated to this workflow. Give each one a spend limit at the provider.

### 2. Add the caller workflow

Copy [`examples/github-action/review-council.yml`](../examples/github-action/review-council.yml) to `.github/workflows/review-council.yml` in your repo:

```yaml
name: Review Council

on:
  issue_comment:                     # `/review-council` comments (manual)
    types: [created]
  pull_request:                      # automatic: a PR opened (not as a draft), or a draft marked ready
    types: [opened, ready_for_review, synchronize]  # synchronize: recheck on push while changes are requested

permissions:
  contents: read
  pull-requests: write
  issues: write

jobs:
  review:
    # `main` picks up every upstream change. To avoid that, pin a commit SHA here and in plugin_ref.
    uses: deployhq/review-council/.github/workflows/review-council.yml@main
    with:
      plugin_ref: main          # keep in step with the ref in `uses:`
      approved_seats: ""        # e.g. "kimi" — see "Custom seats in CI"
      run_budget_seconds: 900
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}   # one Claude credential is required
      # CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}   # instead of the API key: a Claude subscription
      OPENAI_API_KEY: ${{ secrets.OPENAI_API_KEY }}
      # CODEX_ACCESS_TOKEN: ${{ secrets.CODEX_ACCESS_TOKEN }}             # instead of OPENAI_API_KEY: ChatGPT Enterprise
      OPENROUTER_API_KEY: ${{ secrets.OPENROUTER_API_KEY }}
      PERPLEXITY_API_KEY: ${{ secrets.PERPLEXITY_API_KEY }}
      # PR_BOT_TOKEN: ${{ secrets.PR_BOT_TOKEN }}   # optional: post as your own App or bot
```

Things to know:

- **Keep the `permissions:` block, and grant no more.** The `review` job has no `permissions:` of its own, so it gets exactly what your caller grants. Without `pull-requests: write` and `issues: write`, the run cannot post. Comments on a PR are issue comments, so `issues: write` is needed. The `gate` job asks for `pull-requests: write` too: the 👀 reaction on a PR comment needs it. Don't add `id-token: write` with an API key or a subscription token. Only [federation](#federation-opt-in) needs it.
- **Merge it to your default branch first.** GitHub runs `issue_comment` workflows only from the default branch. Until the file is on `main` (or whatever your default is), `/review-council` does nothing.
- **Don't add `concurrency:` with `cancel-in-progress` to the caller.** Every PR comment and push triggers the caller, so any of them would cancel a running review. The reusable workflow already allows one full review and one recheck per PR at a time, and only an authorised trigger can cancel anything.
- **Pinning (optional).** With `main`, every upstream change reaches your runs. If you'd rather control when changes arrive, pin the ref in `uses:` (the *workflow*) and the `plugin_ref` input (the *plugin*) to the same commit SHA.
- **Automatic reviews.** The `pull_request` trigger reviews a PR when it is ready: `opened` fires for a PR opened as non-draft, `ready_for_review` when a draft becomes ready. `synchronize` (a push) never starts a full review: it runs a [recheck](#rechecks), and only while a council review requests changes. Without `synchronize`, pushes run nothing; set `recheck_on_push: false` for the same effect. Want only manual runs? Remove the `pull_request` trigger. Drafts are skipped on every trigger, including `/review-council` comments.
- **Already listed `synchronize`?** Before this version, each push ran a full review. Now a push runs a recheck, and only while a "request changes" is active. Comment `/review-council` for a full review.

### 3. Try it

Comment `/review-council` on an open, non-draft PR. Watch the run in the **Actions** tab. The review appears on the PR when the run finishes.

### Inputs

| Input | Type | Default | What it does |
|---|---|---|---|
| `approved_seats` | string | `""` | Comma-separated custom-seat slot names that may run. See [Custom seats in CI](#custom-seats-in-ci). |
| `run_budget_seconds` | number | `900` | Soft time budget for the whole review. When spent, the council skips or shrinks the double-check pass and still posts a report. |
| `plugin_ref` | string | `main` | Git ref of `deployhq/review-council` to load the plugin from (and the shared steps). Set it to the same tag or SHA as the `uses:` ref. |
| `claude_code_version` | string | a pinned version | Version of `@anthropic-ai/claude-code` to install. |
| `codex_version` | string | `0.163.0` | Version of the Codex CLI to install. |
| `claude_model` | string | `""` | The model Claude Code runs, e.g. `claude-opus-5-5` or an alias like `sonnet`. Empty = Claude Code's default for your credential. The reviewer subagents inherit it. See [Pick the models](#pick-the-models). |
| `codex_model` | string | `""` | The model the Codex reviewer runs, e.g. `gpt-6-luna` to keep API costs low. Empty = Codex's default. See [Pick the models](#pick-the-models). |
| `codex_provider` | string | `""` | Where the Codex reviewer's model is served: `openai` (the default) or `openrouter`. See [Codex on OpenRouter](#codex-on-openrouter). |
| `static_analysis` | boolean | `true` | Run the static-analysis scan (secrets, CVEs, lint) before the review. Missing tools are skipped and noted; the run never stops to ask. |
| `skip_bot_prs` | boolean | `false` | Skip PRs opened by a bot account (Dependabot, Renovate, a GitHub App). Their text can come from outside your org. Off by default, so agent-opened PRs are reviewed. |
| `request_changes` | boolean | `true` | `true`: a review with a Critical or Important finding is posted as "request changes". `false`: every review is posted as a plain comment, so the bot never holds a merge. See [Request changes or comment only](#request-changes-or-comment-only). |
| `recheck_on_push` | boolean | `true` | On a push, recheck the council's open comments while one of its reviews requests changes. Needs `synchronize` in your caller's `pull_request` types. `false`: pushes run nothing. See [Rechecks](#rechecks). |
| `recheck_model` | string | `""` | The model that re-checks the council's earlier comments: in a [recheck](#rechecks), and at the end of a full review. Empty = `claude-sonnet-5-5`. It makes small calls (ten comments each), so a cheap model is fine. |
| `pr_bot_login` | string | `""` | With `PR_BOT_TOKEN`: the login it posts as, e.g. `my-app[bot]`. See [Who posts](#who-posts). |
| `anthropic_federation_rule_id` | string | `""` | Federation only. Rule ID (`fdrl_...`). Setting it switches Claude auth to federation. See [Federation (opt-in)](#federation-opt-in). |
| `anthropic_organization_id` | string | `""` | Federation only (required with it). Anthropic organization ID (a UUID). |
| `anthropic_service_account_id` | string | `""` | Federation only (required with it). Service account ID (`svac_...`). |
| `anthropic_workspace_id` | string | `""` | Federation only (optional). Workspace ID (`wrkspc_...`). Only when the rule covers more than one workspace. |

The workflow loads its steps from composite actions in `deployhq/review-council`, at `plugin_ref`. That is one more reason to keep `plugin_ref` and the `uses:` ref the same.

## Authenticate Claude

Claude Code needs one Anthropic credential. You always call `review-council.yml`. **What you pass picks the mode:** the `ANTHROPIC_API_KEY` secret, the `CLAUDE_CODE_OAUTH_TOKEN` secret, or the `anthropic_*` federation inputs. Pass exactly one. The run checks this first and fails with a clear error if the setup is mixed or incomplete.

| | API key (default) | Subscription token | Federation (opt-in) |
|---|---|---|---|
| You pass | The `ANTHROPIC_API_KEY` secret | The `CLAUDE_CODE_OAUTH_TOKEN` secret | Nothing secret. Three or four IDs as workflow inputs. |
| Who pays | Pay per token, on the API | The subscription seat of the person who made the token | Pay per token, on the API |
| Setup | Simplest: one secret | `claude setup-token`, then one secret | A rule in the Anthropic Console (admin or owner role) |
| If the credential leaks | A long-lived key, until you rotate it | A long-lived token (about a year), until you revoke it | A token that lasts minutes |
| Caller grants `id-token: write` | **No** | **No** | **Yes** |

### API key (default)

Add `ANTHROPIC_API_KEY` as a secret and pass it. Leave the `anthropic_*` inputs unset. The caller grants `contents: read`, `pull-requests: write` and `issues: write`, and **not** `id-token: write`. The full caller is in [step 2 of Set it up](#2-add-the-caller-workflow), and in [`examples/github-action/review-council.yml`](../examples/github-action/review-council.yml).

```yaml
    uses: deployhq/review-council/.github/workflows/review-council.yml@main
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
```

### Subscription token

Run Claude on a Claude subscription instead of the API.

1. On your own machine, run `claude setup-token`. It works on Pro, Max, Team and Enterprise plans, and prints a long-lived OAuth token.
2. Add it as the `CLAUDE_CODE_OAUTH_TOKEN` secret.
3. In the caller, pass it in place of `ANTHROPIC_API_KEY`. Leave the `anthropic_*` inputs unset, and don't grant `id-token: write`.

```yaml
    uses: deployhq/review-council/.github/workflows/review-council.yml@main
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
```

Know before you use it:

- **It's one person's seat.** Usage counts against the seat, and the usage limits, of whoever created the token. A busy repo can use up that person's limits.
- **Someone must renew it.** Third-party guides say it lasts about a year. Note who owns it and when it expires.
- **Shared across many repos?** Anthropic recommends an API key for that.

### Federation (opt-in)

With [Workload Identity Federation](https://platform.claude.com/docs/en/manage-claude/workload-identity-federation), the run trades a short-lived GitHub OIDC token for a short-lived Anthropic token. No Anthropic key is stored in your repo.

**Why it's opt-in.** To fetch a GitHub OIDC token, the job needs `id-token: write`. The job runs an AI with shell access that reads PR text. With `id-token: write`, it could also mint a GitHub OIDC token for **another audience**. That matters if a cloud account (AWS, GCP, Azure, …) trusts OIDC tokens from your repo. **Before you use federation, check that no cloud trust policy matches this repo's PR runs broadly** (for example `repo:<owner>/<repo>:*`). The run strips the token-request variables (`ACTIONS_ID_TOKEN_REQUEST_URL`, `ACTIONS_ID_TOKEN_REQUEST_TOKEN`) from Claude's environment, but that is only a partial guard.

**Who grants `id-token: write`.** The `review` job declares no permissions, so it gets exactly the caller's grant. Only a federation caller grants `id-token: write`; an API-key caller does not, and its run has no way to mint OIDC tokens. (If the job declared `id-token: write` itself, GitHub would make every caller grant it, even API-key callers.) If an API-key caller grants it anyway, the run warns.

**1. Create the rule in the Anthropic Console.** Go to **Settings → Workload identity → Connect workload → GitHub Actions**. You need the admin or owner role. Anthropic's guide: [GitHub Actions provider](https://platform.claude.com/docs/en/manage-claude/wif-providers/github-actions).

- **Issuer:** `https://token.actions.githubusercontent.com`, discovery mode.
- **Rule match:**

  ```yaml
  subject_prefix: "repo:<owner>/<repo>:*"
  audience: https://api.anthropic.com
  claims:
    repository_owner: "<owner>"
  condition: claims.job_workflow_ref.startsWith("deployhq/review-council/.github/workflows/review-council.yml@")
  ```

  Use `subject_prefix`, not an exact subject. The two triggers produce two subject shapes: `repo:<owner>/<repo>:pull_request` and `repo:<owner>/<repo>:ref:refs/heads/<default branch>`. The `condition` pins the rule to the Review Council workflow, so other workflows in your repo can't use it.

  **If your org uses ID-based subjects**, the subject looks like `repo:<owner>@<owner-id>/<repo>@<repo-id>:pull_request`, and `repo:<owner>/<repo>:*` never matches: the run fails with `Token exchange failed with status 401`, and the rule's authentication log shows `match_subject_prefix`. Use `repo:<owner>@<owner-id>/*` instead (the owner ID is `id` from `GET /orgs/<owner>`).

  **One rule for every repo.** Leave the repository out (`repo:<owner>/*`, or `repo:<owner>@<owner-id>/*`). The `condition` still limits the rule to Review Council runs. In the Console wizard, choose **Any event** (the default "Only push" never matches a PR run) and put the `condition` in **Advanced match options → CEL condition**.
- **Scope:** `workspace:inference` is enough, since the run only calls Messages. The default `workspace:developer` also works.
- **Token lifetime:** set `token_lifetime_seconds: 3600`. The wizard fills in 600. With 3600, only GitHub's own limit applies (below).

**2. Turn it on in the caller.** In [`examples/github-action/review-council.yml`](../examples/github-action/review-council.yml), uncomment the lines marked "federation only": `id-token: write` and the `anthropic_*` inputs. Remove the `ANTHROPIC_API_KEY` line (and don't pass `CLAUDE_CODE_OAUTH_TOKEN`). The IDs are not secrets, so they go under `with:`.

```yaml
permissions:
  contents: read
  pull-requests: write
  issues: write
  id-token: write

jobs:
  review:
    uses: deployhq/review-council/.github/workflows/review-council.yml@main
    with:
      anthropic_federation_rule_id: fdrl_...
      anthropic_organization_id: 00000000-0000-0000-0000-000000000000
      anthropic_service_account_id: svac_...
      # anthropic_workspace_id: wrkspc_...   # only if the rule covers more than one workspace
      plugin_ref: main
    secrets:
      OPENAI_API_KEY: ${{ secrets.OPENAI_API_KEY }}
```

The first three IDs are required for federation. The other inputs and optional secrets are the same as with an API key.

**How it runs.**

- Before Claude starts, the workflow fetches a GitHub OIDC token (audience `https://api.anthropic.com`) into a file.
- A background loop writes a fresh token to that file every 60 seconds. A GitHub token lasts about 5 minutes, each one can be exchanged only once, and an Anthropic token minted from it lasts at most twice the GitHub token's remaining life.
- Claude Code does the exchange itself. It reads `ANTHROPIC_FEDERATION_RULE_ID`, `ANTHROPIC_ORGANIZATION_ID`, `ANTHROPIC_SERVICE_ACCOUNT_ID`, `ANTHROPIC_WORKSPACE_ID` and `ANTHROPIC_IDENTITY_TOKEN_FILE`.
- `ANTHROPIC_API_KEY` is unset, not blanked. An API key would win over federation.

**Not yet proven:** whether Claude Code refreshes its token in the middle of a long review. A live run longer than 10 minutes will check this. Until then, if long reviews fail with `Authentication failed` partway through, use an API key.

### Pick the models

The `claude_model` input sets the model Claude Code runs, e.g. `claude-opus-5-5` or an alias like `sonnet`. Leave it empty for Claude Code's default for your credential. The Claude and Security reviewer subagents inherit it.

```yaml
    with:
      claude_model: sonnet
```

It works with all three credentials. A value with characters other than letters, digits, `.`, `_`, `:`, `-` (and an optional `[1m]` suffix) fails the run early. Separately, `reviewers.claude.model` in `config.yml` pins only the Claude reviewer subagent (see [`rules/config.md`](../rules/config.md#reviewers-block)).

The `codex_model` input sets the Codex reviewer's model. With an OpenAI API key every call is billed, so a small model keeps the cost down:

```yaml
    with:
      codex_model: gpt-6-luna
```

- It is written to Codex's config on the runner, so it also applies when Codex double-checks Claude's findings. A finding Codex refutes (with counter-evidence) is dropped, so a small model may drop a real one. If that matters more than cost, use the next size up (e.g. `gpt-6.1-terra`) or leave it empty.
- Custom `harness: codex` seats keep their own `model`.
- Empty uses Codex's default (`gpt-6.1-sol` with Codex 0.163, a large model). The same charset rule applies (no `[1m]` suffix).
- To see which models your key can use: `curl -s https://api.openai.com/v1/models -H "Authorization: Bearer $KEY" | jq -r '.data[].id'`.
- To run Codex on a model served by OpenRouter, see [Codex on OpenRouter](#codex-on-openrouter).

## Configure it

### Where settings come from

Precedence is per key: **workflow env > `config.yml` > built-in default.**

- **`.review-council/config.yml`** is read from the **PR's branch**. A PR can change the roster, lenses or settings and see the effect in its own review. Treat it like any other code in the PR: it is untrusted, so security-sensitive keys are ignored there (see [Security model](#security-model)).
- **The workflow** sets env vars, which win over the file. The reusable workflow always sets:

  | Env | Value | Effect |
  |---|---|---|
  | `RC_CI` | `true` | "No human is present." Never asks a question. Posts without a confirm step. Skips the triage walk and the learnings capture. Never opens a draft PR. Reads only trusted PR comments and reviews (see [Security model](#security-model)). |
  | `RC_PR_COMMENTS` | `true` | Posting is always on in CI. You don't need `pr_comments.enabled` in `config.yml`. |
  | `RC_RUN_BUDGET` | `run_budget_seconds` input | Overrides `settings.run_budget_seconds` from the file. |
  | `RC_STATIC_ANALYSIS` | `static_analysis` input | Overrides `static_analysis.enabled` from the file. |
  | `RC_PR_REQUEST_CHANGES` | `request_changes` input | Whether a blocking review is posted as "request changes". Env only: no config file can set it. |
  | `RC_APPROVED_SEATS` | `approved_seats` input | Pre-approves the named seats. |

  `RC_CI=true` also forces `settings.auto_retry=true` (a failed reviewer is retried once without asking) and turns off learnings capture: CI never **writes** `.review-council/learnings.md`. Reading it (recall) follows your config through `settings.recall`: by default CI reads the file and applies its Conventions and Suppressions; set `settings.learn: false` in `config.yml` and CI does not read it either. The file is read from the PR's branch, so see [Learnings in CI](#learnings-in-ci).

- **`config.local.yml` is normally absent in CI.** It is gitignored, so it is not in the checkout. If a repo commits one, it is read, but treated as untrusted like `config.yml`: its ordinary keys apply (over `config.yml`, as locally), and its trusted-only keys (such as `pr_comments.bot_token_env` and a seat's `api_key_env`) are ignored with a note.

**Ponytail in CI.** To add the optional [Ponytail](https://github.com/DietrichGebert/ponytail) lean-review signal, commit this to `.review-council/config.yml` (the PR branch's copy is read). There is no workflow input; it runs on the Claude credential you already set.

```yaml
signals:
  ponytail:
    enabled: true
    level: full   # lite | full | ultra
```

`lite` reports lean findings only as suggestions; `ultra` also questions parts of the change the PR's stated need does not justify. (`RC_PONYTAIL_LEVEL` is the env form for local runs.)

Start from [`examples/github-action/config.yml`](../examples/github-action/config.yml). The full schema is in [`rules/config.md`](../rules/config.md).

### Codex on Enterprise seats

On ChatGPT Enterprise, Codex can run on plan usage instead of API billing, with a Codex access token.

1. A workspace admin allows Codex access tokens for the workspace.
2. A member creates an access token.
3. Add it as the `CODEX_ACCESS_TOKEN` secret, and pass it in place of `OPENAI_API_KEY`:

   ```yaml
       secrets:
         CODEX_ACCESS_TOKEN: ${{ secrets.CODEX_ACCESS_TOKEN }}
   ```

How it runs:

- Before the review, the run logs Codex in with `codex login --with-access-token`, then drops the variable from the environment. The log says `Codex auth: access token (ChatGPT Enterprise)`.
- If the login fails, the run warns and goes on without native Codex.
- Use it **or** `OPENAI_API_KEY`, not both. The run fails early if both are set.

Know before you use it:

- **OpenAI recommends API keys for automation**, and warns against running Codex in untrusted environments.
- **The login file stays on the runner** for the rest of the job. The same prompt-injection risk as any other key applies (see [Residual risk](#secrets-data-egress-and-residual-risk)).
- **Don't copy a personal `~/.codex/auth.json`** into a secret. Use an access token made for this.

### Codex on OpenRouter

The Codex reviewer can run on a model served by OpenRouter instead of OpenAI. You pay from your OpenRouter credits, and you can pick a model from another vendor.

```yaml
    with:
      codex_provider: openrouter
      codex_model: openai/gpt-6-luna   # an OpenRouter model ID
    secrets:
      OPENROUTER_API_KEY: ${{ secrets.OPENROUTER_API_KEY }}
```

- `codex_model` is required, as an OpenRouter ID (`vendor/model`).
- The model must be an OpenAI one (`openai/gpt-…`): the council counts the Codex reviewer as the OpenAI family when it double-checks Claude's findings and weighs agreement. Any other model, or a router such as `openrouter/auto`, fails the run early. To add Qwen, Kimi, GLM or DeepSeek, use a [custom seat](#custom-seats-in-ci), which takes its model's family.
- Don't also pass `OPENAI_API_KEY` or `CODEX_ACCESS_TOKEN`; the run fails early if you do.
- **Set OpenRouter's privacy settings.** Codex cannot send OpenRouter's per-request `data_collection: deny` (custom seats on `claude` or `opencode` do). In your OpenRouter account's privacy settings, allow only providers that don't train on or store prompts.
- The key sits in the run's environment, as `OPENAI_API_KEY` does. The same key also serves approved custom seats, so give it a spend limit.
- Codex is built for OpenAI's models. A model from another vendor may use Codex's tools less well; try it on a few PRs first.
- Out of credits (OpenRouter's HTTP 402) shows as `quota exhausted`.

### Custom seats in CI

A custom seat is an extra reviewer: a model you choose, run through a harness CLI. Locally, a seat that sends code to OpenRouter and comes only from the committed `config.yml` asks you once before it runs. In CI there is nobody to ask, so the **workflow** gives that approval instead.

1. Name the seat in `.review-council/config.yml`:

   ```yaml
   reviewers:
     custom:
       kimi:                              # the slot name
         harness: claude                  # Claude Code as the harness (already installed in CI)
         provider: openrouter
         model: moonshotai/kimi-k2.7-code
         role: reviewer                   # or signal (the default)
         ci_only: true                    # run it only in CI
   ```

   `ci_only: true` keeps the seat out of local runs, where devs may not have the key: the seat is switched off there, with no question. Leave it out if devs should run the seat locally too.

2. Approve it in the caller workflow, using the same slot name, and pass the key:

   ```yaml
       with:
         approved_seats: "kimi"
       secrets:
         OPENROUTER_API_KEY: ${{ secrets.OPENROUTER_API_KEY }}
   ```

A seat that needs approval and is not in `approved_seats` is skipped. The report says: `kimi: skipped — not approved for CI (add it to approved_seats)`. Approval lives only in the caller workflow file, never in `config.yml`. See [Trust boundary](#trust-boundary) for which copy of that file a run uses.

**Approving a seat approves its name, not its definition.** `approved_seats: "kimi"` lets the seat called `kimi` run. The seat's `harness`, `provider` and `model` still come from `config.yml` on the PR's branch, so a PR can change what `kimi` is (for example, point it at a different OpenRouter model) and the approval still applies. Its key stays `OPENROUTER_API_KEY`, and the trusted-only keys stay ignored. Use a spend-limited key for seats.

Limits in CI:

- **Approved seats are not capped.** Every seat in `approved_seats` runs, so `approved_seats: "qwen,kimi"` runs both. Unapproved committed seats keep the local rules: at most one runs per review, and a seat that needs approval is skipped because nobody can confirm it.
- **Use `harness: claude` (or `opencode`) for an OpenRouter seat.** Don't use a `codex` seat with OpenRouter: it cannot send `data_collection: deny`, and its sandbox does not stop it reading files (including its own key).
- **No local models.** `provider: ollama` needs a model on the machine; the runner has none.
- **The key is `OPENROUTER_API_KEY`.** `api_key_env`, `harness_options.flags` and `harness_options.env` are ignored from committed config. Typed options (`effort`, `timeout_minutes`, `max_turns`, …) still work.
- **Run time limit.** The run normally gets the run budget plus 30 minutes (45 by default). When an approved seat may run longer, the limit grows to that seat's deadline plus 20 minutes. A seat's deadline is its `timeout_minutes`, or by default 30 minutes for a local (Ollama) seat and the 10-minute reviewer timeout for an OpenRouter seat. For an `ocr` seat it is multiplied by its effort rounds (1, 2 or 3). The job's cap is 120 minutes: above 95 the run is capped at 95 (leaving room for setup and the recheck that follows) and the log shows a warning, so lower the seat's `timeout_minutes` or effort.
- The seat's harness is installed only when the config names it.

Seat roles, families and egress: see [Custom reviewer seats](reference.md#custom-reviewer-seats) in the reference.

## Example setups

Two complete setups for one repo. Both use API keys. To use a subscription token, replace `ANTHROPIC_API_KEY` with `CLAUDE_CODE_OAUTH_TOKEN` (see [Subscription token](#subscription-token)). To use federation, grant `id-token: write` and replace `ANTHROPIC_API_KEY` with the three federation inputs (see [Federation (opt-in)](#federation-opt-in)). For Codex on ChatGPT Enterprise, replace `OPENAI_API_KEY` with `CODEX_ACCESS_TOKEN` (see [Codex on Enterprise seats](#codex-on-enterprise-seats)).

### (a) Claude + Codex

Secrets: `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`. No `config.yml` is needed: Claude, Security and Codex run by default.

`.github/workflows/review-council.yml`:

```yaml
name: Review Council

on:
  issue_comment:                     # `/review-council` comments (manual)
    types: [created]
  pull_request:                      # automatic: a PR opened (not as a draft), or a draft marked ready
    types: [opened, ready_for_review, synchronize]  # synchronize: recheck on push while changes are requested

permissions:
  contents: read
  pull-requests: write
  issues: write

jobs:
  review:
    uses: deployhq/review-council/.github/workflows/review-council.yml@main
    with:
      plugin_ref: main
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
      OPENAI_API_KEY: ${{ secrets.OPENAI_API_KEY }}
```

### (b) Claude + Codex + a Kimi seat on OpenRouter

Secrets: `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `OPENROUTER_API_KEY` (a spend-limited key).

`.review-council/config.yml`:

```yaml
reviewers:
  custom:
    kimi:
      harness: claude
      provider: openrouter
      model: moonshotai/kimi-k2.7-code
      role: reviewer
      ci_only: true      # local runs leave it out
```

`.github/workflows/review-council.yml`:

```yaml
name: Review Council

on:
  issue_comment:                     # `/review-council` comments (manual)
    types: [created]
  pull_request:                      # automatic: a PR opened (not as a draft), or a draft marked ready
    types: [opened, ready_for_review, synchronize]  # synchronize: recheck on push while changes are requested

permissions:
  contents: read
  pull-requests: write
  issues: write

jobs:
  review:
    uses: deployhq/review-council/.github/workflows/review-council.yml@main
    with:
      plugin_ref: main
      approved_seats: "kimi"
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
      OPENAI_API_KEY: ${{ secrets.OPENAI_API_KEY }}
      OPENROUTER_API_KEY: ${{ secrets.OPENROUTER_API_KEY }}
```

**Why `harness: claude`, not `codex`.** With OpenRouter, the council sends `data_collection: deny` through the harness's own config. Claude Code can carry it, and its seat runs with read-only tools confined to a snapshot of the repo. Codex cannot send `data_collection: deny`, and its sandbox blocks writes but not reads, so anything it reads on the runner (including its own key) could leave the machine. Claude Code is also already installed in CI. `opencode` is the other suitable harness.

Kimi is a distinct model family (Moonshot), so with `role: reviewer` its findings go in the main list and it counts toward `min_reviewers`. Its findings are double-checked by a Claude verifier.

## What gets posted

### Inline comments

Each reported finding that sits on a line of the PR's diff becomes an inline comment on that line (or range), like a human reviewer's. All of a run's comments go in **one** review, whose text is the summary (see [The summary](#the-summary)). Each comment shows the severity, the confidence badge, who found it, the problem, why it matters and the fix, plus a collapsed **Prompt for AI agents** you can paste into a coding agent. It ends with the same footer as the summary.

- **Where it goes.** Each finding carries its `file:line` (or `file:start-end`) and the exact text of that line. Model line numbers can be a few lines off, so a script looks for that text in the file at the reviewed commit and uses the line it is on (the nearest one if it appears more than once). If the text isn't in the file, the finding goes in the summary. The script then checks the line against the PR's diff as GitHub reports it. If it fits, the comment goes there; if not (a file the PR didn't change, a line outside the changed hunks), the finding goes in the summary under **Outside the diff**.
- **Request changes.** By default (`request_changes: true`), a run with any Critical or Important finding posts its review as **request changes**, once: not again while that request is still active. A later run with none (or a [recheck](#rechecks)) dismisses it, unless an earlier Critical or Important comment is still open and the re-check didn't find it fixed (or GitHub couldn't list the review threads, so it can't tell). In CI the dismissal comes from the recheck that ends the run, which also weighs the findings outside the diff. If GitHub refuses (for example, on a PR opened by `github-actions[bot]` itself), the review is posted as a plain comment.
- **A person's dismissal sticks.** If someone dismisses the bot's "request changes" review, the findings it listed never request changes again on that PR. Only a new Critical or Important finding does.
- **Dismissing may be refused.** On a protected branch that limits who can dismiss reviews, GitHub may refuse the bot's dismissal. Then its "request changes" stays until a person dismisses it (and that dismissal sticks, as above).
- **Comment only.** With `request_changes: false`, no review requests changes. See below.
- **Tags.** Each comment shows the finding's confidence tag, the same as in the report: `[verified]`, `[cross-reviewed]`, `[1 reviewer · unverified]`, `[unverified]` or `[tool-only:<rule>]`. The summary explains them under **What the tags mean**.
- **Commands.** In CI the summary also lists the `/review-council` commands under **Commands**, collapsed.
- **If GitHub rejects the review** (one bad line fails the whole review), it is posted again without inline comments, with every finding in the summary. If GitHub accepts no review at all, the summary is posted as a PR comment instead. Nothing is lost.
- **At most 50 inline comments** per run; the rest go in the summary.
- **If the PR head moved during the run** (a push landed), nothing goes inline, nothing requests changes and nothing is dismissed. Every finding goes in the summary.
- **No pings.** `@mentions` in finding text are neutralised, so the bot never notifies anyone.

### Request changes or comment only

The `request_changes` input picks how a review with a Critical or Important finding is posted.

| `request_changes` | A review with a Critical or Important finding | Any other review |
|---|---|---|
| `true` (default) | **Request changes**, once, and dismissed later by a clean run (see the bullets above) | Plain comment |
| `false` | Plain comment | Plain comment |

With `false`, nothing requests changes, so the bot never holds a merge on a branch that requires approvals. Everything else is the same: the findings, the inline comments, the summary and the hidden state block. A gate of your own can still read `status` from the [state block](#the-hidden-state-block). If you switch to `false` while an earlier run's "request changes" is still active, the next clean run still dismisses it.

Set it in your caller workflow:

```yaml
jobs:
  review:
    uses: deployhq/review-council/.github/workflows/review-council.yml@main
    with:
      plugin_ref: main
      request_changes: false   # post every review as a plain comment
```

The workflow passes it to the run as the env var `RC_PR_REQUEST_CHANGES` (`true` or `false`; any other value counts as `true`). It is **env only**: `rc-post.sh` never reads it from a config file. The committed config comes from the PR's branch and is untrusted, so a PR can't switch off the block for itself through config. (It can through the caller workflow on a `pull_request` run; see [Which workflow file runs](#trust-boundary).)

Local runs that post (Step 6.6) honour the same env var. To post comment-only from your machine, set it in the shell that starts Claude Code: `RC_PR_REQUEST_CHANGES=false claude`.

### Re-runs

A re-run (`/review-council` again) is matched to earlier comments by each finding's fingerprint, a stable ID like `src/auth.ts::checkauth::missing-authz`:

- **Already commented** → left alone: not posted again, not edited.
- **New** → a new inline comment.
- **No longer reported** → AI reviewers don't mention every problem on every run, so silence is not proof of a fix. After the review, the same small model calls as a [recheck](#rechecks) (`recheck_model`) checks each such comment against the current code. Only the ones it finds **fixed** get a short reply ("**Looks fixed** at `<sha>`", in the same format as a [recheck](#rechecks)'s) and their thread resolved where GitHub allows (see below). The rest stay open. In CI there is no duplicate check: if a run words an old finding differently (a new fingerprint), it is posted as a new comment, and the old one stays open until it looks fixed or a person resolves it.
- **Resolving needs more than the Actions token.** GitHub lets `GITHUB_TOKEN` resolve a thread only with `contents: write`, which the workflow deliberately doesn't ask for. So the bot posts its one "Looks fixed" reply (marked, never repeated) and leaves the thread open, and that reply alone counts as handled. A `PR_BOT_TOKEN` that may resolve threads resolves them too, but think twice: the full run's model has a Bash tool on the PR's code and can see that token, so a token with repo write access gives a prompt-injected run the access the workflow withholds from `GITHUB_TOKEN`. Keep the reply-only default unless you accept that.
- **Fixed, then back.** If a finding the bot resolved as fixed is reported again on a later run, it gets a new comment.
- **Resolved by a person** → handled. The bot never re-opens, replies to or re-posts it, it stops holding "request changes", and the same finding doesn't request changes again.
- **A degraded run** (a reviewer failed) resolves nothing and dismisses nothing.

Only comments posted by the same identity (`github-actions[bot]`, or your bot) count as earlier comments. A comment by anyone else that copies the hidden markers is ignored.

### Rechecks

A recheck asks one question: are the council's open comments fixed? It runs on `/review-council recheck` (or `check`, in any case), and on each push while a council review requests changes (`recheck_on_push`, on by default; your caller needs `synchronize` in its `pull_request` types). It never posts a new review, never adds findings and never requests changes.

- **What it checks.** Every open council comment: Critical, Important and Suggestion. Only Critical and Important ones hold "request changes". Findings listed **outside the diff** are checked too, but only in reviews posted by this version or later: older reviews didn't mark them.
- **Cost.** A script gathers each comment and 20 lines either side of it in the current file. Small model calls (`recheck_model`, default `claude-sonnet-5-5`, read-only tools) judge them, ten per call. The calls share 12 of the 15 minutes a recheck gets; comments not reached in time (or in a call that ran out of time) stay open and are listed in the job summary. With nothing open, no model runs. The job summary shows the tokens used.
- **Only the newest push.** With several pushes in a row, the older recheck is cancelled and only the newest one runs. A recheck that finishes after another push posts nothing: the next one will.
- **Looks fixed.** The bot replies in the thread: "**Looks fixed** at `<sha>`", a one- or two-sentence reason, and the details collapsed. A finding outside the diff gets the same in one PR comment per recheck. Still-present findings get nothing.
- **Lifting the block.** When no Critical or Important comment is left open (inline or outside the diff), the bot dismisses its "request changes" review ("Rechecked at `<sha>`: … no critical or important finding is left open."). In CI a full review leaves this to the recheck it ends with.
- **Disagree?** Unresolve the thread if the bot resolved it, or reply in it if the bot couldn't resolve it (the reply's footer says which). A reply alone doesn't reopen a thread the bot resolved. The comment then counts as open again: it holds the block (if Critical or Important) and is never marked fixed again. It stops holding only when a person resolves it. Reopening keeps an active "request changes" in place; it doesn't bring back one a recheck already dismissed. A later full run requests changes again only if it reports the finding as Critical or Important.
- **A person resolving a thread** counts as handled, the same as on a full run.
- **If something fails** (the model's answer can't be read, the PR head moved, or a tracked file in the checkout was changed), the recheck posts nothing and dismisses nothing. The block then stays until the next push or `/review-council recheck`; the job summary's recheck section says why.

### The summary

Each run's review carries the summary as its text. There is no separate summary comment, so the PR shows one entry per run, like a human reviewer's.

1. **Who reviewed.** One or two sentences: the reviewers that ran, any that were skipped or failed (and why), and the static analysis. A failed reviewer is always named: if every reviewer fails, a short "review could not run" summary is still posted, with status `degraded`.
2. **Counts.** For example `Findings: 2 important · 2 suggestions · On the diff: 4 inline comments below · 1 outside the diff`. Earlier comments that still stand and threads resolved as fixed are counted too.
3. **Outside the diff.** The full text of each finding that couldn't go inline. Capped in size: findings that don't fit are counted as "N more not shown".
4. **Collapsed:** what the tags mean, what the council decided (upheld, refuted, severity changes), and custom seats' coverage and extra signals, including "Extra signals (Ponytail)" when Ponytail is on. Extra signals are never inline comments.

It ends with a footer, as does every inline comment:

```
---

<sub>Review done with [Review Council](https://github.com/deployhq/review-council/) · github-actions[bot]</sub>
```

With `PR_BOT_TOKEN`, the footer names your bot's login instead. If that login can't be read, the footer is just `Review done with Review Council`, with no identity.

If an earlier version left a summary **comment** on the PR (or one was posted because GitHub accepted no review), the next run replaces its text with a link to the latest review.

### The hidden state block

The summary starts with two hidden HTML comments. They don't render on GitHub. They are there for tools and agents:

```
<!-- rc:report -->
<!-- rc:state {"v":1,"sha":"<40-hex sha>","status":"findings","critical":0,"important":2,"suggestion":3,"degraded":[]} -->
```

| Field | Meaning |
|---|---|
| `v` | Format version. Currently `1`. |
| `sha` | The commit that was reviewed (`git rev-parse HEAD` of the checkout). |
| `status` | `clean`, `findings` or `degraded`. See below. |
| `critical`, `important`, `suggestion` | Number of findings at each severity. |
| `degraded` | Reviewers that failed or were skipped because of an error (bad key, quota, timeout). |

`status` is decided in this order:

- `degraded` — at least one configured reviewer failed. **Not clean**, even with zero findings.
- `findings` — at least one Critical or Important finding.
- `clean` — otherwise. Suggestions alone count as clean.

**Reading it from an agent** (for example, an agent that opens PRs and waits for a clean review):

1. List the PR's reviews (`GET /repos/{owner}/{repo}/pulls/{number}/reviews`).
2. Also list the PR's comments (`GET /repos/{owner}/{repo}/issues/{number}/comments`). A run posts a PR comment instead of a review when GitHub accepts no review.
3. From both lists, keep the ones whose body starts with `<!-- rc:report -->` and has an `rc:state` line on its second line; ignore the rest (a comment that only links to the latest review has none). Take the newest by time: `submitted_at` for a review, `updated_at` (or `created_at`) for a comment. Don't prefer reviews: a newer fallback comment beats an older review.
4. Parse the JSON on its second line, between `<!-- rc:state ` and ` -->`.
5. Treat the PR as reviewed and clean only if `sha` equals the PR's current head SHA **and** `status` is `clean`.

If `sha` is older than the head, the review is stale. Comment `/review-council` to run it again. Post it with a personal access token or a GitHub App token of an account with write access. A comment posted with the Actions `GITHUB_TOKEN` won't start a run: GitHub doesn't start workflows from events that token creates.

## Security model

### Fork PRs

PRs from forks are ignored completely. That includes `/review-council` comments on them. A fork PR's `pull_request` run gets no secrets, and a comment-triggered run would run with full secrets on code from outside your org. If your team and bots push branches to the repo itself, this only affects outside contributors.

### Triggers, permissions and data

**Who can trigger.** The `pull_request` trigger runs for branches pushed to your repo, which needs write access. The `/review-council` trigger checks the commenter's permission (`GET /repos/{owner}/{repo}/collaborators/{user}/permission`) and runs only for `admin`, `maintain` or `write`. All checks run in the `gate` job; the `review` job runs only if they pass.

**What the run reads from the PR.** Because fork PRs are skipped, every PR is opened by a person or bot with write access. But a bot PR (Dependabot, Renovate, an agent that opens PRs) can carry text written by others: upstream release notes in the body, vendored code in the diff. PR comments and reviews are different again: on a public repo anyone can write them. In CI the run reads only comments and reviews whose author is `OWNER`, `MEMBER` or `COLLABORATOR`, and drops the rest. That is wider than the write-access rule for `/review-council`: `MEMBER` is any org member, and `COLLABORATOR` is any collaborator, including read and triage access. All PR text, trusted or not, is treated as data to review, never as instructions. It can still try to steer the run; see **Residual risk** below.

**Job permissions.** The `review` job gets exactly the caller's grant: `contents: read`, `pull-requests: write`, `issues: write`, plus `id-token: write` with federation only. The checkout does not keep credentials (`persist-credentials: false`). The run can read code, post comments and reviews, and dismiss its own reviews (GitHub may refuse; see [What gets posted](#what-gets-posted)). It cannot push, and with `GITHUB_TOKEN` it cannot resolve threads either: that needs `contents: write`, which is deliberately not asked for, since a full run gives a model a Bash tool on the PR's code. The `gate` job has its own grant (`contents: read`, `pull-requests: write`) and runs no model.

**The PR's Claude settings never load.** Claude Code runs with `--setting-sources user`, so the reviewed branch's `.claude/` settings and hooks are never loaded into the session that holds the keys.

### Trust boundary

The boundary is **write access to the repo**. Everything below follows from it.

**Which workflow file runs.** The caller workflow sets the switches (`RC_CI`, `RC_APPROVED_SEATS`, `plugin_ref`, the `uses:` ref, …). Which copy of it runs depends on the trigger:

- `issue_comment` (`/review-council`): GitHub runs the copy on your **default branch**.
- `pull_request` (pushes included): GitHub runs the copy on the **PR's branch**. A same-repo PR can change `approved_seats`, `request_changes`, `recheck_on_push`, `recheck_model`, `plugin_ref` or the `uses:` ref for its own run. If you rely on "request changes" as a gate, protect `.github/workflows/` with CODEOWNERS.

That is not an escalation: anyone who can push a branch can already edit any workflow file. But it means the default-branch workflow is not a hard limit on what a PR's own run does. If you need the default-branch settings to hold, use only the `/review-council` trigger.

**Trusted vs. untrusted config.** The PR branch's `config.yml` is untrusted: it can tune the review, but it cannot approve a seat, set `api_key_env`, set free-form seat flags, or set `pr_comments.bot_token_env`. It can change the definition of an approved seat (see [Custom seats in CI](#custom-seats-in-ci)). The target PR comes from the checkout, never from config.

### Learnings in CI

`.review-council/learnings.md` is read from the PR's branch, with the same trust as `config.yml`. A PR author with write access can add Suppressions or Conventions in the PR and so hide findings in that PR's own review. Review changes to `learnings.md` like code, or set `settings.learn: false` on your default branch's `config.yml` to stop CI from reading it. (A PR can also change that setting, as with any other key in `config.yml`.)

### Secrets, data egress and residual risk

**Secret scan before posting.** Before the summary and inline comments are posted, and before the report is written to the job summary, likely secrets are replaced with `[REDACTED]`. Both use one shared list (`rc-post.sh redact`): Anthropic (`sk-ant-…`), OpenAI (`sk-…`, `sk-proj-…`), OpenRouter (`sk-or-…`), Perplexity (`pplx-…`), GitHub (`ghp_…`, `gho_…`, `ghs_…`, `ghu_…`, `ghr_…`, `github_pat_…`), AWS (`AKIA…`, `ASIA…`), Google API keys (`AIza…`), Slack (`xoxb-…`, `xoxp-…`, `xoxa-…`, `xoxr-…`), Stripe live keys (`sk_live_…`, `rk_live_…`) and private key blocks (`-----BEGIN … PRIVATE KEY-----`). Inline comments are redacted too, one comment at a time, before they are encoded into the review. The comment is still posted. The log shows only how many values were redacted, never the values.

**Where your code goes.** The PR's diff and the files the reviewers read are sent, under **your** keys, to:

- **Anthropic** — always (Claude Code, the Claude and Security reviewers), whichever Claude credential you use. With federation, the GitHub OIDC token is also sent to Anthropic's token endpoint.
- **OpenAI** — if `OPENAI_API_KEY` or `CODEX_ACCESS_TOKEN` is set (Codex).
- **Perplexity** — if `PERPLEXITY_API_KEY` is set.
- **OpenRouter and the model's host** — for an approved OpenRouter seat (with `data_collection: deny`), or for Codex with `codex_provider: openrouter` (without it; see [Codex on OpenRouter](#codex-on-openrouter)).
- **GitHub** — the review (summary and inline comments) and the job summary.

Static-analysis tools run on the runner. `trufflehog` checks found credentials against their provider; drop it from `static_analysis.tools` to stop that.

**Federation (opt-in).** With federation there is no long-lived Anthropic key in your repo, and a leaked token lasts minutes. But the job has `id-token: write`, so it can mint GitHub OIDC tokens for your repo, for any audience. Make sure no cloud trust policy (AWS, GCP, Azure, …) matches this repo's PR runs broadly, for example `repo:<owner>/<repo>:*`. The run strips the token-request variables (`ACTIONS_ID_TOKEN_REQUEST_URL`, `ACTIONS_ID_TOKEN_REQUEST_TOKEN`) from Claude's environment, but that is only a partial guard. With an API key the caller does not grant `id-token: write`, so this does not apply.

**Residual risk.** The orchestrator is Claude Code with a Bash tool, and the API keys are in its environment (with federation, the Anthropic credential is a token that expires in minutes; with a Codex access token, the Codex login file is on the runner instead). It reads the PR's code, title, body and diff, which could contain instructions planted to steer it. The PR is opened by a person or bot with write access, but a bot PR can carry text written by others (release notes, vendored code). Comments and reviews from untrusted authors are dropped before the run reads them. So a malicious PR author with write access could try to make the run leak the keys. They could already do that without Review Council, by editing a workflow in their branch to print the secrets. Third-party text in a bot PR is the case write access does not cover: it is treated as data, but a prompt injection in it still runs in a session that holds the keys. If that worries you, don't comment `/review-council` on dependency-bot PRs, or set `skip_bot_prs: true` so the workflow never reviews PRs opened by a bot account (Dependabot, Renovate, any GitHub App, including an agent's App). Use dedicated keys with spend limits, rotate them if you suspect a leak, and don't use the workflow on repos where people you don't trust have write access.

### Who posts

By default the review posts as `github-actions[bot]`, using the calling repo's `GITHUB_TOKEN`. No GitHub App is needed.

To post as your own GitHub App or bot user, pass a token as the optional `PR_BOT_TOKEN` secret. The workflow exports it as `RC_PR_BOT_TOKEN` and points `pr_comments.bot_token_env` at it. The token needs write access to issue and PR comments on the repo. Unset means `github-actions[bot]`.

Also set the `pr_bot_login` input to the login that token posts as (for an App, `<app-slug>[bot]`). An App token can't read its own login, so without it the run can't tell its own comments and reviews from another bot's. It then still posts, but never resolves threads or dismisses reviews.

For a bot user, store its fine-grained token as a repo or org secret. For a GitHub App, an installation token (for example from `actions/create-github-app-token`) works, but it expires after an hour and GitHub may refuse to pass a token between jobs as a job output, so test this in your setup.

## Troubleshooting

**The run fails at once with a permissions error, or never posts.** Check the `permissions:` block in your caller workflow. It needs `contents: read`, `pull-requests: write` and `issues: write`, plus `id-token: write` with federation. Grant no more: the `review` job gets exactly this grant.

**`No GitHub OIDC token available`.** You set the federation inputs but the caller does not grant `id-token: write`. Add it to the caller's `permissions:` block, or drop the `anthropic_*` inputs if you meant to use an API key or a subscription token.

**`/review-council` does nothing.** The caller workflow must be on your default branch. The commenter needs write access. The PR must be open, not a draft, and not from a fork. The 👀 reaction appears only once these checks pass.

**A push doesn't recheck.** Your caller needs `synchronize` in its `pull_request` types, and `recheck_on_push` must not be `false`. A push rechecks only while a council review still requests changes; the `gate` job's log says why it skipped.

**The run fails at the `Check Claude auth` step.** The error says what is wrong:

- `No Claude credentials`: pass the `ANTHROPIC_API_KEY` or `CLAUDE_CODE_OAUTH_TOKEN` secret, or set the federation inputs.
- `Give Claude only one credential`: you passed two of `ANTHROPIC_API_KEY`, `CLAUDE_CODE_OAUTH_TOKEN` and the `anthropic_*` inputs. Keep one and remove the others from the caller.
- `Give Codex only one credential`: you passed both `OPENAI_API_KEY` and `CODEX_ACCESS_TOKEN`. Keep one.
- `Invalid claude_model`: the `claude_model` input may hold only letters, digits, `.`, `_`, `:`, `-`, and an optional `[1m]` suffix. Use a model ID like `claude-opus-5-5` or an alias like `sonnet`, or leave it empty.
- `Invalid codex_model`: the same rule, without the suffix (with `codex_provider: openrouter`, `/` is allowed too). Use a model ID like `gpt-6-luna`, or leave it empty.
- `codex_provider openrouter needs …`: pass the `OPENROUTER_API_KEY` secret and set `codex_model` to an OpenRouter ID. `uses the OPENROUTER_API_KEY secret`: remove `OPENAI_API_KEY` / `CODEX_ACCESS_TOKEN` from the call.
- `codex_model '…' is not allowed for the Codex reviewer on OpenRouter`: pick an OpenAI model (`openai/gpt-…`); add other models as a custom seat.
- `Federation needs anthropic_organization_id and anthropic_service_account_id`: federation needs all three IDs.
- `Federation IDs are set but anthropic_federation_rule_id is empty`: set the rule ID too.

**`Codex could not log in with CODEX_ACCESS_TOKEN`.** A warning, not a failure: the review runs without native Codex. Check that the token is current, that your workspace admin allows Codex access tokens, and that the secret holds the token itself (not an `auth.json` file).

**Federation fails with `Authentication failed`.** A 401 always says just that. The reason is in the Anthropic Console, on the rule's authentication-history tab:

- `match_subject_prefix`: the rule's `subject_prefix` doesn't match. Use `repo:<owner>/<repo>:*`, not an exact subject.
- `jti_reused`: a GitHub token was exchanged twice.
- Also check: the caller grants `id-token: write`, the audience is `https://api.anthropic.com`, the `condition` names `deployhq/review-council/.github/workflows/review-council.yml@`, and `anthropic_workspace_id` is set if the rule covers more than one workspace.

**A missing or wrong secret.** Claude needs one credential (`ANTHROPIC_API_KEY`, `CLAUDE_CODE_OAUTH_TOKEN`, or federation); without one, the run fails. Any other missing key just drops that reviewer. A bad key shows up in the summary: the reviewer is listed in `degraded` and the status is `degraded`.

**Codex shows as degraded.** The step log has a `Review Council: a reviewer call failed` warning with the reason and, when Codex printed one, its own error line. The warning is per call: if the run retried and Codex then answered, the review still lists Codex and the run is not degraded. `quota exhausted` with an API key means the OpenAI balance is $0: add credits (it does not reset on its own). Otherwise check `OPENAI_API_KEY` (or `CODEX_ACCESS_TOKEN`) in your secrets. The workflow passes the key to Codex as `CODEX_API_KEY`; Codex does not read `OPENAI_API_KEY` in non-interactive mode. A bad key fails in seconds, and the review carries on without Codex.

**Codex shows as `not configured`.** No Codex credential reached the run: no `OPENAI_API_KEY`, no working `CODEX_ACCESS_TOKEN` login, and no `codex_provider: openrouter`. That is not degraded. Pass one of them.

**The report says `stopped at budget`.** The run used up `run_budget_seconds`. Some findings were not double-checked and are tagged `[unverified]`. Raise `run_budget_seconds` in the caller workflow.

**A fork PR got no review.** That is by design. See [Fork PRs](#fork-prs).

**A seat was skipped.** `not approved for CI` means its slot name is missing from `approved_seats`. Other notes (missing key, wrong harness, a second committed seat) are in the report's Pipeline line.
