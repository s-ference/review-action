#!/usr/bin/env bash
# Puts the workspace at the pull request's head, takes the reviewer's configuration from
# the base branch, writes the diff and description to files for the reviewer, and
# removes the GitHub credentials the checkout left behind.
set -euo pipefail

cd "${GITHUB_WORKSPACE}"

# actions/checkout keeps its token where git can find it. The reviewer gets no GitHub
# token, so remove it once the fetches are done.
drop_credentials() {
  local key file
  while read -r key; do
    file="$(git config --local --get "${key}")"
    if [[ "${file}" == *git-credentials-* ]]; then
      rm -f -- "${file}"
      git config --local --unset-all "${key}"
    fi
  done < <(git config --local --name-only --get-regexp '^includeif\..*\.path$' || true)
  git config --local --unset-all "http.${GITHUB_SERVER_URL:-https://github.com}/.extraheader" || true
}

# Whatever happens below, the token does not outlive this script.
trap drop_credentials EXIT

if [ "${MODE}" = task ]; then
  exit 0
fi

if [ "$(git rev-parse --is-shallow-repository)" = true ]; then
  git fetch --quiet --no-tags --unshallow origin
fi
git fetch --quiet --no-tags origin \
  "+refs/heads/${BASE_REF}:refs/remotes/origin/${BASE_REF}" "${HEAD_SHA}"

# actions/checkout's default on pull_request is the merge commit, which review comments
# cannot be attached to.
if [ "$(git rev-parse HEAD)" != "${HEAD_SHA}" ]; then
  git checkout --quiet --detach "${HEAD_SHA}"
fi

# OpenCode config in the repository can add providers, plugins and MCP servers, all of
# which run next to the API key, and the instructions file steers the reviewer. A pull
# request's version of either takes effect only once merged.
paths=(opencode.json opencode.jsonc .opencode)
if [ -n "${INSTRUCTIONS_FILE}" ]; then paths+=("${INSTRUCTIONS_FILE}"); fi
if [ "${UNTRUSTED:-}" = true ]; then
  # From a fork, files that agents load as instructions are written by someone without
  # access. Drop every copy; the root AGENTS.md comes back from the base branch below.
  find . -path ./.git -prune -o \( -name AGENTS.md -o -name CLAUDE.md \) -print0 \
    | xargs -0 rm -rf --
  # The repository's own OpenCode config can add tools (MCP servers, commands) that run
  # next to the API key. A fork's review runs with none of it, not even the base branch's.
  rm -rf -- opencode.json opencode.jsonc .opencode
  paths=(AGENTS.md)
  if [ -n "${INSTRUCTIONS_FILE}" ]; then paths+=("${INSTRUCTIONS_FILE}"); fi
fi
for path in "${paths[@]}"; do
  on_base=false
  if git cat-file -e "origin/${BASE_REF}:${path}" 2> /dev/null; then on_base=true; fi
  if [ "${on_base}" = false ] && [ ! -e "${path}" ] && [ ! -L "${path}" ]; then continue; fi
  rm -rf -- "${path}"
  if [ "${on_base}" = true ]; then
    git checkout --quiet "origin/${BASE_REF}" -- "${path}"
    echo "using ${path} from origin/${BASE_REF}"
  else
    echo "::notice::${path} is new in this pull request and is ignored until merged"
  fi
done

# The reviewer of a fork's pull request may not read outside the checkout, and a symlink
# is a way out of it (to the process environment, which holds the API key).
if [ "${UNTRUSTED:-}" = true ]; then
  find . -path ./.git -prune -o -type l -print0 | xargs -0 rm -f --
fi

# The reviewer has no GitHub token, so hand it the pull request as files.
rm -rf .sference-review
mkdir .sference-review
git diff "origin/${BASE_REF}...HEAD" > .sference-review/diff.patch
gh pr view "${PR_NUMBER}" --repo "${GITHUB_REPOSITORY}" --json title,body,author \
  --jq '"# " + .title + "\n\nAuthor: " + .author.login + "\n\n" + (.body // "")' \
  > .sference-review/pull-request.md
