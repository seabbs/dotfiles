# Cloud agents

What the unattended cloud agents run from. Everything here is tracked so
their behaviour changes by editing this repo, not by editing a routine
through a web form where nobody can see what changed.

    environment/setup.sh       the image: Julia, R, gh, the registry
    environment/personal.sh    CLAUDE.md and skills, for Sam's own sessions
    prompts/bot-worker.md      what the worker agent is told to do
    routines/bot-worker.json   the worker routine, as a template
    prompts/bot-reviewer.md    what the reviewer driver is told to do
    routines/bot-reviewer.json the reviewer routine, as a template

Two agents, with opposite shapes. The worker reads instructions and does
the work itself. The reviewer does no reviewing: it runs
`scripts/review-bot.sh`, which reads each pull request in a bwrap sandbox
that holds no credential, and posts as the review app afterwards. That
split is the whole point. A reviewer reads diffs written by anyone, and
the session that reads them should not be the session holding the key.

The worker's two discovery scripts live in `scripts/`, not here, because
they are useful from a terminal too:

    scripts/bot-tasks-scan.sh  work Sam has tagged the bot into
    scripts/dep-prs-scan.sh    dependency bumps whose CI is red

Both are read-only and print JSON, so running either shows what the next
run would pick up without it picking anything up.

Each routine's own prompt is one line: read its prompt file and follow
it. So a change here reaches the next run with no routine edit.

Nothing here needs the `claude/` submodule. A cloud session clones this
repo and may not init submodules, so the agent depends only on `cloud/`
and `scripts/`.

## Sam's own cloud sessions

A cloud session reads nothing from `~/.claude` on Sam's machines.
Paste this as the setup script of the environment Sam works in:

    #!/bin/bash
    raw=https://raw.githubusercontent.com/seabbs/dotfiles/main/cloud
    curl -fsSL $raw/environment/setup.sh | bash || true
    curl -fsSL $raw/environment/personal.sh | bash || true

It fetches both scripts from here, so later changes need no edit in the
web form. It brings the EpiAware skills too. The packages come from the
General registry, which `setup.sh` clones. Results are cached for about
two days. Keep `personal.sh` out of the environment the worker and
reviewer run in, because it would add to their instructions.

## The account

Routines belong to the **personal** Claude account
(`s.e.abbott12@gmail.com`), which is the one with GitHub connected. archie
is logged into it. The LSHTM account has no GitHub connection and no
routines, and a routine created there fails in a confusing way rather than
an obvious one.

Check before creating anything:

    jq -r '.oauthAccount.emailAddress' ~/.claude.json

## Creating or updating a routine

From a Claude Code session on archie, ask it to create the routine from
the template in `cloud/routines/`, filling in two placeholders:

- `ENVIRONMENT_ID` — the environment to run in, from the routine API's
  environment list
- `FRESH_UUID` — a new lowercase v4 UUID

Then run it once by hand and read the run log. The first run is what tells
you whether the repo clone, the token and the toolchain are all there.

For the worker, the `allowed_tools` list includes `Task` for subagents; if
the first run cannot dispatch one, that name is what to check. The
reviewer's list deliberately leaves out `Task`, `Write` and `Edit`: it
drives a script and has no business doing the work itself.

The reviewer has one more first-run failure worth knowing. It reports and
stops if `review-bot-token.sh --check` cannot name the app, which is what
a missing or wrongly pathed `REVIEW_BOT_KEY` looks like. That check is
first on purpose. Without it the run finds work, reviews it, and then
fails to post, having spent the money.

## Secrets

**This repo is public.** Nothing here holds a credential, and nothing here
should ever print one.

The agent acts as seabbs-bot and nothing else. Its token reaches the
session as `GH_TOKEN` from the environment's secret store, so it is set
once where the routine runs and never appears in a commit. A fine-grained
PAT limited to the owners in the prompt, with contents, pull requests and
issues write, is enough. It does not need admin, and it cannot merge
anything.

Because the repo is public, the prompt is public too. Anyone can read how
to get the agent's attention. That is the reason the trigger rules are
mechanical rather than a matter of judgement: only Sam's comments are
instructions, the mention has to start a line, and the checks live in
`scripts/bot-tasks-scan.sh` where they can be read and tested. Treat a PR
to this repo that edits the prompt or either scan script as a change to
what the bot is allowed to do.

## The ledger

`review-bot.sh` keeps a ledger at `~/.local/share/review-bot/reviews.log`,
a row per review with the cost and the turn count. On archie that file
accumulates. In the cloud it lives as long as the run does, which is the
point of the hour: one container reviews several pull requests and the
ledger is how the driver reports on all of them at the end.

Nothing carries it to the next run, and nothing needs to. GitHub holds
the record of which pull requests have been reviewed, and
`last_bot_review` in `scripts/review-bot.sh` reads it there before every
review, so a fresh container cannot repeat one.

The one thing a fresh container does lose is the stamp that says how far
back to look. Without it every run is a first run, which sets the stamp
to now and matches nothing, so the automatic path would never fire.
`REVIEW_BOT_SINCE` pins it from the environment instead, and
`scripts/tests/test-review-bot-since.sh` holds that case.

## Secrets the reviewer needs

The worker needs `GH_TOKEN` and nothing else. The reviewer needs three
more, because it posts as a GitHub App rather than as seabbs-bot:

    REVIEW_BOT_KEY      path to the app private key inside the container
    REVIEW_BOT_APP_ID   the app id
    REVIEW_BOT_MAX_PRS  how many to review per run, 6 for an hourly poll
    REVIEW_BOT_SINCE    the date before which pull requests are left alone
    REVIEW_BOT_REQUIRE_SANDBOX=1

`REVIEW_BOT_REQUIRE_SANDBOX` makes a missing bwrap fatal for that review
rather than a logged fallback. Set it wherever the app key is in reach.
A Mac has no bwrap and posts nothing, so it is left unset there.

`REVIEW_BOT_KEY` is a path, not the key itself, so the environment writes
the PEM to a file at `0600` and sets the variable to point at it. The
agent never reads it: `scripts/review-bot-token.sh` mints a one-hour
installation token from it, and only the posting step ever sees that.

`scripts/review-bot-token.sh` documents how the app was made and what
permissions it holds.

## Schedule

The worker runs four times a day, at 00:00, 06:00, 12:00 and 18:00 UTC.
The reviewer runs hourly at half past, so the two never start together.

The routine API's minimum interval is one hour, so a faster poll is not
schedulable. For work that should be picked up sooner, attach a GitHub
webhook trigger to the same routine so an event fires it directly, and
leave the cron as the sweep that catches whatever the webhook missed.

The reviewer's cron does not replace archie's. Archie polls every five
minutes, which is what makes a review arrive while you are still looking
at the pull request; the cloud routine is the hourly sweep that keeps
running when archie is off, asleep or logged out. The two do not need to
agree with each other: both ask GitHub whether a pull request has already
been reviewed, so whichever gets there first settles it. Turn archie's
off only if an hour's wait is acceptable.
