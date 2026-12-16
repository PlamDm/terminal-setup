# Agent instructions

## Git delivery

- After completing and validating a repository task, commit the task-related changes and push them to the current branch's upstream. Do not leave completed changes only in the worktree.
- If the current branch has no upstream, push it to `origin` under the same branch name and set the upstream. Do not redirect changes to `main` or another branch.
- Before every push, ask the user to confirm the GitHub login (username) for the push and verify that the configured authentication matches it when possible. Never request or store passwords, tokens, or other credentials; if the identity cannot be verified, stop before pushing.
- Before staging, inspect the worktree and diffs. Stage only changes belonging to the requested work; preserve unrelated pre-existing or untracked work, and ask before including anything whose scope is unclear.
- Never force-push, rewrite history, or amend commits unless the user explicitly requests it. If validation or pushing is blocked, report the blocker plainly.

## Install layout

- The local checkout may be named `personal-tools`.
- The default ignored install output is the sibling `output/` directory.
- Keep the GitHub repository slug `PlamDm/terminal-setup` unless the user asks
  to rename the remote repository.
- Retain `/personal-tools/` in `.gitignore` for existing legacy output trees.
