---
name: mark-pr-agent
description: Prepend the standard agent-generated draft notice to the current pull request description before human first-pass review.
---

Add a draft notice to the current PR description indicating it is agent-generated and needs a first-pass human review before requesting reviews from others.

1. Get the current PR number and body with `gh pr view --json number,body`.
2. Prepend the following notice to the PR description:
   `**This is entirely from an agent so do not review until I have pinged for review as I will do a first pass**`
3. Update the PR description via `gh pr edit --body-file`.
4. Confirm the notice was added.
