#!/usr/bin/env bash
# Puts the workspace at the pull request's head with the history a diff needs, and takes
# the repository's OpenCode config from the base branch.
set -euo pipefail

cd "${GITHUB_WORKSPACE}"
[ "${MODE}" != task ] || exit 0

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
# which run next to the API key. A pull request's version takes effect only once merged.
for path in opencode.json opencode.jsonc .opencode; do
  on_base=false
  if git cat-file -e "origin/${BASE_REF}:${path}" 2> /dev/null; then on_base=true; fi
  if [ "${on_base}" = false ] && [ ! -e "${path}" ]; then continue; fi
  rm -rf -- "${path}"
  if [ "${on_base}" = true ]; then
    git checkout --quiet "origin/${BASE_REF}" -- "${path}"
    echo "using ${path} from origin/${BASE_REF}"
  else
    echo "::notice::${path} is new in this pull request and is ignored until merged"
  fi
done
