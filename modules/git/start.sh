#!/usr/bin/env bash
set -euo pipefail
trap 'echo -e "${RED}[Git] Error on line $LINENO${NC}"' ERR

# Color definitions
BLUE='\033[0;34m'; BOLD_BLUE='\033[1;34m'
WHITE='\033[0;37m'; GREEN='\033[0;32m'
YELLOW='\033[0;33m'; RED='\033[0;31m'
NC='\033[0m'

# Header function
header() {
  echo -e "${BLUE}───────────────────────────────────────────────${NC}"
  echo -e "${BOLD_BLUE}$1${NC}"
}

# Configuration
GIT_STATUS="${GIT_STATUS:-false}"
GIT_DIR="${GIT_DIR:-/home/container/www}"
GIT_BRANCH="${GIT_BRANCH:-}"
GIT_RESET="${GIT_RESET:-false}"

# If disabled, skip immediately
if ! [[ "$GIT_STATUS" =~ ^(true|1)$ ]]; then
  exit 0
fi

# Start header
header "[Git] Checking & Updating Repository"

# Ensure git is available
command -v git > /dev/null 2>&1 \
  || { echo -e "${RED}[Git] Git not installed; skipping.${NC}"; exit 0; }

# Ensure target dir exists and is a repo
if [[ ! -d "$GIT_DIR/.git" ]]; then
  echo -e "${YELLOW}[Git] No Git repo in '$GIT_DIR'; skipping.${NC}"
  exit 0
fi

# Change to git directory
cd "$GIT_DIR"

# Update remote URL with credentials if USERNAME and ACCESS_TOKEN are provided
if [[ -n "${USERNAME:-}" ]] && [[ -n "${ACCESS_TOKEN:-}" ]]; then
  echo -e "${WHITE}[Git] Updating remote URL with provided credentials…${NC}"

  # Get current remote URL
  CURRENT_URL=$(git config --get remote.origin.url)

  if [[ -n "$CURRENT_URL" ]]; then
    # Extract domain and repo path from current URL
    # Remove any existing credentials from URL
    CLEAN_URL=$(echo "$CURRENT_URL" | sed -E 's|https://[^@]*@|https://|')

    # Extract domain (github.com, gitlab.com, etc.)
    GIT_DOMAIN=$(echo "$CLEAN_URL" | sed -E 's|https://([^/]+)/.*|\1|')

    # Extract repo path (user/repo.git)
    GIT_REPO=$(echo "$CLEAN_URL" | sed -E 's|https://[^/]+/(.*)|\1|')

    # Construct new URL with credentials
    NEW_URL="https://${USERNAME}:${ACCESS_TOKEN}@${GIT_DOMAIN}/${GIT_REPO}"

    # Update remote URL
    git remote set-url origin "$NEW_URL"
    echo -e "${GREEN}[Git] Remote URL updated with credentials.${NC}"
  else
    echo -e "${YELLOW}[Git] No remote URL found; skipping credential update.${NC}"
  fi
else
  echo -e "${WHITE}[Git] No credentials provided; using existing configuration.${NC}"
fi

current=$(git symbolic-ref --quiet --short HEAD 2>/dev/null) || current=""
GIT_BRANCH="${GIT_BRANCH//[[:space:]]/}"
reset_mode=false
[[ "$GIT_RESET" =~ ^(true|1)$ ]] && reset_mode=true

# The checked-out branch and, like git pull, the remote branch it tracks
# (e.g. a local "master" that tracks "origin/main" after a rename on GitHub)
use_checked_out_branch() {
  local upstream_remote upstream_ref
  branch="$current"
  remote="origin"
  remote_branch="$current"
  upstream_remote=$(git config --get "branch.${current}.remote" 2>/dev/null) || upstream_remote=""
  upstream_ref=$(git config --get "branch.${current}.merge" 2>/dev/null) || upstream_ref=""
  if [[ "$upstream_ref" == refs/heads/* && -n "$upstream_remote" ]] \
    && git config --get "remote.${upstream_remote}.url" > /dev/null 2>&1; then
    remote="$upstream_remote"
    remote_branch="${upstream_ref#refs/heads/}"
  fi
}

# The explicit refspec also works for clones made with --single-branch
fetch_branch() {
  echo -e "${WHITE}[Git] Fetching ${remote}/${remote_branch}…${NC}"
  git fetch --quiet "$remote" "+refs/heads/${remote_branch}:refs/remotes/${remote}/${remote_branch}"
}

# A detached HEAD may be on purpose (a pinned commit or tag), so only GIT_RESET moves it
if [[ -z "$current" ]] && { [[ -z "$GIT_BRANCH" ]] || ! $reset_mode; }; then
  echo -e "${YELLOW}[Git] No branch is checked out (detached HEAD); skipping.${NC}"
  [[ -z "$GIT_BRANCH" ]] \
    || echo -e "${YELLOW}[Git] Check out '${GIT_BRANCH}' in the console, or set GIT_RESET to 1 to switch to it on every start.${NC}"
  exit 0
fi

if [[ -n "$GIT_BRANCH" ]] && git check-ref-format --branch "$GIT_BRANCH" > /dev/null 2>&1; then
  # GIT_BRANCH wins. If it is the branch that is checked out, its tracking settings are used
  # like git pull does; otherwise the branch of the same name on origin.
  if [[ "$GIT_BRANCH" == "$current" ]]; then
    use_checked_out_branch
  else
    branch="$GIT_BRANCH"
    remote="origin"
    remote_branch="$GIT_BRANCH"
  fi
  if ! fetch_branch; then
    if [[ -z "$current" || "$current" == "$GIT_BRANCH" ]]; then
      echo -e "${RED}[Git] Failed to fetch origin/${GIT_BRANCH}. Starting with the current code.${NC}"
      exit 0
    fi
    # A typo in GIT_BRANCH doesn't stop the updates of the branch that is checked out
    echo -e "${YELLOW}[Git] GIT_BRANCH '${GIT_BRANCH}' was not found on the remote; check the name. Updating the checked-out branch '${current}' instead.${NC}"
    use_checked_out_branch
    if ! fetch_branch; then
      echo -e "${RED}[Git] Failed to fetch ${remote}/${remote_branch}. Starting with the current code.${NC}"
      exit 0
    fi
  fi
else
  if [[ -z "$current" ]]; then
    echo -e "${RED}[Git] GIT_BRANCH '${GIT_BRANCH}' is not a valid branch name; skipping.${NC}"
    exit 0
  fi
  [[ -z "$GIT_BRANCH" ]] \
    || echo -e "${YELLOW}[Git] GIT_BRANCH '${GIT_BRANCH}' is not a valid branch name. Updating the checked-out branch '${current}' instead.${NC}"
  use_checked_out_branch
  if ! fetch_branch; then
    echo -e "${RED}[Git] Failed to fetch ${remote}/${remote_branch}. Starting with the current code.${NC}"
    exit 0
  fi
fi
target="${remote}/${remote_branch}"

before=$(git rev-parse --short HEAD 2>/dev/null) || before=""

if [[ "$GIT_RESET" =~ ^(true|1)$ ]]; then
  # Match the remote branch exactly, even after a force push. Local commits and
  # changes to tracked files are discarded; untracked files (.env, dependencies,
  # build output) stay.
  echo -e "${WHITE}[Git] GIT_RESET enabled: resetting '${branch}' to ${target}…${NC}"
  if ! git checkout --quiet --force -B "$branch" "$target"; then
    echo -e "${RED}[Git] Failed to reset to ${target}. Starting with the current code.${NC}"
    exit 0
  fi
else
  if [[ "$current" != "$branch" ]]; then
    echo -e "${WHITE}[Git] Switching from '${current}' to '${branch}'…${NC}"
    # git switch only switches branches, it never touches files like checkout can
    if ! git switch --quiet "$branch" 2> /dev/null \
      && ! git switch --quiet -c "$branch" "$target"; then
      echo -e "${RED}[Git] Failed to switch to '${branch}' (local changes in the way?). Starting with the current code.${NC}"
      exit 0
    fi
  fi
  # Fast-forward only: never creates merge commits
  if ! git merge --quiet --ff-only "$target"; then
    echo -e "${RED}[Git] Failed to update '${branch}': it differs from ${target} (force push?) or local changes are in the way.${NC}"
    echo -e "${YELLOW}[Git] Starting with the current code. Set GIT_RESET to 1 to always match the remote branch exactly.${NC}"
    exit 0
  fi
fi
after=$(git rev-parse --short HEAD)

if [[ "$before" == "$after" ]]; then
  echo -e "${GREEN}[Git] Already up to date (${branch} @ ${after}).${NC}"
else
  echo -e "${GREEN}[Git] Updated ${branch}: ${before:-none} → ${after}.${NC}"
fi
