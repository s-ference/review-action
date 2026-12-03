<h1><img src="assets/banner.svg" alt="Sference Review" width="640"></h1>

Code review for GitHub by open-weight models. The reviewer runs on DeepSeek V4.1 Flash by
default, or any other open-weight model served by [Sference](https://sference.com), such as
GLM-5.3. Add your API key and it works: no config files, no prompt to write.

- **Pull request review.** Reviews each pull request when it opens, leaves findings as
  inline comments and a short summary. Comment `/review` to run it again, or
  `/ask <question>` to ask about the diff.
- **Nightly security review.** Reads the whole repository overnight, when Sference's
  off-peak discount applies, and keeps one issue up to date with what it found.

The reviewer is an agent, not a single prompt: it reads the surrounding code, searches
for callers, and can run a test to check a suspicion before reporting it. It is built
with [OpenCode](https://opencode.ai), an open-source agent.

## What it costs

Open-weight models are priced well below closed frontier models, which is what makes
reviewing every pull request, and a whole repository every night, affordable.

- **Pay as you go.** You pay per token for what each review uses. See
  [pricing](https://sference.com/pricing) for current prices per model.
- **Cheaper at night.** Requests during off-peak hours are discounted, which is why the
  nightly security review runs then.
- **Flat rate.** If you review a lot, a
  [Sference subscription](https://sference.com/subscriptions) covers DeepSeek V4.1 Flash
  and GLM 5.3 for a fixed monthly price instead of per-token billing.

## Where your code goes

A review sends parts of your code to the model, so it matters who runs it:

- **Processed in Europe.** Sference runs its API and its GPUs in Europe.
- **Zero data retention.** With Sference's zero data retention tier, request content is
  processed in memory and deleted when the request completes.
- **SOC 2.** Sference has completed a SOC 2 Type I examination.

Details and the Trust Center are on [sference.com/security](https://sference.com/security).

## Quick start

1. Create an API key in the [Sference console](https://app.sference.com) and add it to
   your repository as a secret named `SFERENCE_API_KEY`
   (Settings → Secrets and variables → Actions).
2. Add `.github/workflows/sference-review.yml`:

```yaml
name: Sference Review

on:
  pull_request:
    types: [opened, ready_for_review]
  issue_comment:
    types: [created]
  pull_request_review_comment:
    types: [created]

permissions:
  contents: read
  pull-requests: write
  issues: write

jobs:
  review:
    uses: s-ference/review-action/.github/workflows/review.yml@v1
    secrets:
      sference-api-key: ${{ secrets.SFERENCE_API_KEY }}
```

That is the whole setup. Open a pull request to see it work.

To review with another model or point at your own instructions file, add `with:`:

```yaml
    uses: s-ference/review-action/.github/workflows/review.yml@v1
    with:
      model: zai-org/GLM-5.3
    secrets:
      sference-api-key: ${{ secrets.SFERENCE_API_KEY }}
```

## Teaching it your repository

The reviewer works without any setup, but it reviews better when it knows your rules.
Add a file at `.github/sference-review.md` and write, in plain language, what a reviewer
new to the repository would need to be told:

```markdown
# Reviewing this repository

- Python 3.12, FastAPI, Postgres. Run tests with `make test`; never against a real database.
- Every new endpoint needs an entry in `docs/api.md` and a test under `tests/api/`.
- Database migrations must be backwards compatible: the previous release runs against them.
- Do not comment on formatting or import order; a linter handles those.
- Money is integer cents everywhere. A float holding an amount is a bug.
```

Things worth putting there: how to run the tests, conventions the code does not make
obvious, mistakes that have bitten you before, and what you do not want comments about.

The file is used when it exists; a different path goes in the `instructions` input. The
reviewer also reads the repository's root `AGENTS.md`, so rules you already wrote for
coding agents apply without copying them. On a pull request both are taken from the base
branch, so a change to them takes effect once merged.

## Nightly security review

Runs on a schedule instead of on pull requests. With no `prompt`, the task is a security
review of the repository; findings go to an issue titled "Nightly security review", which
later runs rewrite instead of opening a new one. A night with no findings opens nothing.

```yaml
name: Nightly security review

on:
  schedule:
    - cron: "0 2 * * *" # 02:00 UTC, inside the off-peak window all year
  workflow_dispatch:

permissions:
  contents: read
  issues: write

jobs:
  security:
    runs-on: ubuntu-latest
    timeout-minutes: 75
    steps:
      - uses: s-ference/review-action@v1
        with:
          sference-api-key: ${{ secrets.SFERENCE_API_KEY }}
          timeout-minutes: 60
```

GitHub schedules run in UTC. Sference's off-peak hours are 22:00–06:00 Europe/Berlin,
so a start between 21:00 and 03:00 UTC is inside them all year, with room for the run to
finish. See Sference pricing for the current discount. Set `prompt` to run a different nightly task over the repository (a
dependency audit, a dead-code report), and `issue-title` to name its issue.

On a **public repository** the issue and the job log are public, so a scheduled run
refuses to start unless you set `allow-public-report: true`. Think twice before
publishing security findings that way.

## Inputs

The inputs of the action. The quick start's workflow accepts `model`, `instructions`,
`allow-fork-prs` and `runs-on`.

| Input | Default | |
| --- | --- | --- |
| `sference-api-key` | required | Your Sference API key. |
| `model` | `deepseek-ai/DeepSeek-V4.1-Flash` | Any Sference model id, for example `zai-org/GLM-5.3`. |
| `instructions` | `.github/sference-review.md` | File with extra instructions for the reviewer: your conventions, what to focus on. Used when it exists. On pull requests it is read from the base branch. |
| `allow-fork-prs` | `false` | Review pull requests from forks when someone with write access asks. See [Pull requests from forks](#pull-requests-from-forks). |
| `prompt` | security review | Scheduled runs: the task to run over the repository. |
| `issue-title` | `Nightly security review` | Scheduled runs: the issue the report goes to. |
| `allow-public-report` | `false` | Scheduled runs: allow running on a public repository. |
| `timeout-minutes` | `25` | How long the reviewer may run. |
| `github-token` | `github.token` | Token used to read the pull request and post comments. |
| `opencode-version` | `2.4.3` | OpenCode version to run. |

## Pull requests from forks

Pull requests from forks are skipped by default: their code is written by someone
without access to your repository. To have them reviewed, opt in:

```yaml
    uses: s-ference/review-action/.github/workflows/review.yml@v1
    with:
      allow-fork-prs: true
    secrets:
      sference-api-key: ${{ secrets.SFERENCE_API_KEY }}
```

A fork's pull request is then reviewed when someone **with write access comments
`/review` or `/ask`** on it. It is never reviewed just because it opened, since GitHub
gives those runs no secrets.

On a fork's pull request the reviewer **reads the code but cannot run anything**: no
shell, no web access, no files outside the checkout, and none of the tools your
repository's own OpenCode config adds. Whatever the pull request says, the
reviewer has no way to reach your API key or send it anywhere. The review is a little
shallower for it, because the reviewer cannot run a test to confirm a suspicion.

Text in the pull request can still try to steer what the review says, so read a fork's
code yourself before you merge it, as you would anyway. This works only when the action
checks the repository out itself, as in the quick start.

## Letting the reviewer run your tests

With the quick start, the reviewer can read, search and run anything that needs no setup.
To let it run your tests, use the action directly in a job of your own: check out,
install your dependencies, then call the action, which uses the workspace it finds.

**Private repositories only.** Your setup steps run the pull request's own code (install
scripts, build hooks) before the action can check where it comes from. On a public
repository, a pull request from a fork could run code next to your secrets that way, so
public repositories should stay with the quick start.

```yaml
jobs:
  review:
    # Only people in the repository can start a run by commenting; the quick start's
    # workflow does this for you.
    if: >-
      github.event_name == 'pull_request'
      || (
        contains(fromJson('["OWNER","MEMBER","COLLABORATOR"]'), github.event.comment.author_association)
        && (
          contains(github.event.comment.body, '/review')
          || contains(github.event.comment.body, '/ask')
        )
      )
    runs-on: ubuntu-latest
    timeout-minutes: 40
    steps:
      - uses: actions/checkout@v7
        with:
          ref: refs/pull/${{ github.event.pull_request.number || github.event.issue.number }}/head
          fetch-depth: 0
      - uses: actions/setup-node@v7
      - run: npm ci
      - uses: s-ference/review-action@v1
        with:
          sference-api-key: ${{ secrets.SFERENCE_API_KEY }}
```

The triggers and permissions are the same as in the quick start; the full file is
[`examples/review-with-tests.yml`](examples/review-with-tests.yml).

## Security

A review puts an AI agent with a shell next to your API key, and what it reads can try to
talk it into misusing it. The action is built around that, and a few choices on your side
limit what a mistake can cost.

### Who can start a review

Only people who could already read your repository's secrets:

- The pull request author, or whoever comments `/review` or `/ask`, must have **write
  access** to the repository.
- Pull requests **from forks are skipped** unless you turn on `allow-fork-prs`, and are
  then reviewed without a shell. Drafts and comments from bots are skipped too.
- It refuses to run on `pull_request_target`.

### Your API key

- **Use a dedicated key with a daily or monthly limit.** Create one in the Sference
  console just for this action and set a limit on it. A daily limit suits a review bot:
  one runaway night cannot use up the month. If the key ever leaks, the cost is capped and
  you revoke that one key without touching anything else.
- **Keep it in an Actions secret**, never in the workflow file. GitHub masks secrets in
  logs, and does not give them to pull requests from forks.
- The Sference API address is fixed inside the action. OpenCode configuration in the
  repository (`opencode.json`, `.opencode/`) and the instructions file are taken from the
  base branch, so a pull request cannot redirect the key, add tools or rewrite the
  reviewer's instructions before it is merged.
- **What remains:** on pull requests from your own repository and on scheduled runs, the
  key is in the environment of an agent with a shell. Text it reads, in the code or on a
  web page it fetches, could instruct it to spend tokens or to send the key somewhere.
  The action removes the key from the posted answer if it appears there, but it cannot
  catch every route. That is what the limit on the key is for.

### What the reviewer can do

- **It is not given a GitHub token.** The action hands it the diff and the description as
  files, and posts its comments for it, so it has nothing to approve a pull request,
  push or touch issues with. Its shell works on a throwaway checkout.
- **That shell runs on the same runner as the step that posts.** On your own team's pull
  requests and on scheduled runs the reviewer can run commands, so a reviewer that was
  talked into it by text it read could tamper with the runner and reach the token the
  posting step uses. Reviews of forks have no shell. Keep the workflow's permissions to
  the ones below, so that token can do little.
- Give the workflow only the permissions in the examples (`contents: read`,
  `pull-requests: write`, `issues: write`); the action uses them to post.
- **Keep other secrets out of the job.** Anything in the job's `env:` is visible to the
  reviewer. Pass a secret only to the step that needs it.
- Use GitHub-hosted runners, which are discarded after each job. On a self-hosted runner
  the reviewer can read whatever the runner's user can.
- Pin the action to a release (`@v1`) or, for the strictest setup, to a commit SHA.

To report a vulnerability in this action, see [SECURITY.md](SECURITY.md).

## Limits of this version

This is a first version. What it does not do yet:

- **While it works, the reviewer sees the diff, the description and the code, nothing
  else on GitHub.** It cannot look up earlier comments on the pull request, or other
  pull requests and issues. The action posts its comments and the nightly issue for it.
- **Pull requests from forks are reviewed without running anything**, and only when
  someone with write access asks.
- **It comments, it does not fix.** It never pushes commits.
- **The reviewer and the step that posts share one runner.** A separate posting job
  would isolate the GitHub token fully; see [Security](#security).
- Linux runners only (`ubuntu-latest`, x64 or arm64).

Missing something? [Open an issue](https://github.com/s-ference/review-action/issues).

## License

MIT. OpenCode is a trademark of Anomaly; this project is not affiliated with or endorsed
by Anomaly.
