# Git Update Module

Updates the Git repository in your application folder on every start, before the other modules and the web server start.

## Features

- Conditional execution based on `GIT_STATUS` (1/0)
- Follows `GIT_BRANCH`, or the branch that is checked out if it is empty (and, like `git pull`, the remote branch it tracks). Changing `GIT_BRANCH` switches the branch on the next start, also for repositories cloned with a single branch
- If `GIT_BRANCH` is not found on the remote (typo, deleted branch), a warning is shown and the checked-out branch is updated instead
- A detached HEAD (a pinned commit or tag) is left alone, unless `GIT_RESET` is `1`
- Fast-forward only: never creates merge commits
- `GIT_RESET=1` makes the folder match the remote branch exactly, also after a force push
- If the update fails, the error is shown and the server starts with the current code
- Skips quietly if Git is missing or the folder is not a Git repository
- Updates the remote URL with `USERNAME` and `ACCESS_TOKEN` for private repositories
- Runs right after the auto-update module, so the other modules and your app see the new code
- Colorized, structured output

## Configuration

| Env Variable   | Default                | Description                                    |
|----------------|------------------------|------------------------------------------------|
| `GIT_STATUS`   | `0`                    | Update the repository on startup               |
| `GIT_BRANCH`   | ``                     | Branch to follow, empty for the branch that is checked out |
| `GIT_RESET`    | `0`                    | `1`: match the remote branch exactly (see below) |
| `GIT_DIR`      | `/home/container/www`  | Path to the Git repository                     |
| `USERNAME`     | ``                     | Git username for private repositories          |
| `ACCESS_TOKEN` | ``                     | Personal access token for private repositories |

The repository itself is cloned by the installation script from `GIT_ADDRESS` (and `GIT_BRANCH`, if set). This module only keeps it up to date.

## Force pushes and local changes

By default the module only fast-forwards. If the branch was rewritten on the remote (force push, rebase) or you changed tracked files in `www/` by hand, the update fails, the console says why, and the server starts with the current code.

With `GIT_RESET=1` the module runs the equivalent of `git fetch` and `git reset --hard origin/<branch>` instead:

- Local commits and changes to tracked files in `www/` are discarded
- Untracked files stay: `.env`, `vendor/`, uploads and everything else that is not in the repository

## Example Output

```bash
───────────────────────────────────────────────
[Git] Checking & Updating Repository
[Git] No credentials provided; using existing configuration.
[Git] Fetching origin/main…
[Git] Updated main: 3b8c1bf → a92bf16.
```

With `GIT_RESET=1` an extra line shows that the reset mode is on:

```bash
───────────────────────────────────────────────
[Git] Checking & Updating Repository
[Git] No credentials provided; using existing configuration.
[Git] Fetching origin/main…
[Git] GIT_RESET enabled: resetting 'main' to origin/main…
[Git] Updated main: 3b8c1bf → a92bf16.
```

## Notes

- `vendor/` is usually in `.gitignore`, so it stays in place. The Composer module installs the packages after the update
