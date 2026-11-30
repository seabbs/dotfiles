# Cloud agents

What the unattended cloud agents run from. Everything here is tracked so
their behaviour changes by editing this repo, not by editing a routine
through a web form where nobody can see what changed.

    environment/setup.sh       the image: Julia, R, gh, the registry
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

## State

A cloud session gets a fresh container every run, so a bot that keeps its
ledger on disk forgets every review the moment the run ends. That is how a
reviewer posts the same review twice.

`scripts/bot-state.sh` keeps the ledger in a private repository instead.
`review-bot.sh` pulls it before it starts and pushes it at the end,
including after a run that failed part way, so nothing has to remember to
call it. It does this only when `BOT_STATE_REPO` is set, so a host
without one keeps working exactly as it did. GitHub stays the first check for
"have we reviewed this already" — see `last_bot_review` in
`scripts/review-bot.sh` — and the ledger is the record that outlives the
container and holds what GitHub does not: cost, turns, and how many
re-reviews the agent has asked for.

    BOT_STATE_REPO    owner/repo holding it, default seabbs/bot-state
    BOT_STATE_OFF=1   turn it off, for a host that keeps its own disk

`--add-readme` matters: a repository with no commits has no `main` for
the clone to ask for, so every run would fail to read or write it.

Two hosts pushing in the same minute is expected once archie's crontab
carries `BOT_STATE_REPO` too. Until it does, the ledger is the cloud's
alone and archie keeps its own; GitHub is the duplicate guard either way,
so nothing is posted twice in the meantime.

The ledger is append only and merges by taking both sets of rows in time
order. The one-line stamps are not a list, so they take one value each:
the later `last-poll`, and the earlier `since`, because `since` is the
floor under which a pull request is too old to pick up and the later of
two would silently raise it. `scripts/tests/test-bot-state.sh` holds
those cases.

The state repository is private and must exist before the first run:

    gh repo create seabbs/bot-state --private --add-readme \
      --description "Ledgers for the unattended agent bots"
    gh api -X PUT repos/seabbs/bot-state/collaborators/seabbs-bot \
      -f permission=push

It holds review targets, costs and timestamps, which is not secret, but it
is not worth publishing either. seabbs-bot needs push on it, and the
fine-grained PAT used as `GH_TOKEN` needs it in scope, or the push at the
end of every run fails and the next run starts with no memory.

## Secrets the reviewer needs

The worker needs `GH_TOKEN` and nothing else. The reviewer needs three
more, because it posts as a GitHub App rather than as seabbs-bot:

    REVIEW_BOT_KEY      path to the app private key inside the container
    REVIEW_BOT_APP_ID   the app id
    REVIEW_BOT_MAX_PRS  how many to review per run, 6 for an hourly poll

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
running when archie is off, asleep or logged out. Set `BOT_STATE_REPO` in
archie's crontab as well and they share one ledger, so neither spends a
review on what the other has just done. Turn archie's off only if
an hour's wait is acceptable.
