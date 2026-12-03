#!/usr/bin/env bash
# Decides whether this event gets a run, and resolves what the later steps need.
#
# A run puts the API key in front of an agent with a shell, so only people who could
# already read the repository's secrets may start one: whoever opened the pull request or
# commented must have write access. A pull request from a fork is skipped unless
# allow-fork-prs is on, and is then reviewed without a shell.
set -euo pipefail

out() { echo "$1=$2" >> "${GITHUB_OUTPUT}"; }
event() { jq -r "$1" "${GITHUB_EVENT_PATH}"; }

skip() {
  echo "::notice title=Sference Review skipped::$1"
  out run false
  exit 0
}

has_write() {
  local permission
  permission="$(gh api "repos/${GITHUB_REPOSITORY}/collaborators/$1/permission" \
    --jq .permission 2>/dev/null)" || return 1
  [ "${permission}" = admin ] || [ "${permission}" = write ]
}

has_repo=false
if git -C "${GITHUB_WORKSPACE}" rev-parse --git-dir > /dev/null 2>&1; then
  has_repo=true
  out has-repo true
fi

case "${GITHUB_EVENT_NAME}" in
  pull_request_target)
    echo "::error::Sference Review does not run on pull_request_target: it would hand the API key to code from a fork. Use pull_request."
    exit 1
    ;;

  schedule | workflow_dispatch)
    [ "${HAS_API_KEY}" = true ] || { echo "::error::sference-api-key is empty"; exit 1; }
    if [ "$(gh api "repos/${GITHUB_REPOSITORY}" --jq .private)" != true ] \
      && [ "${ALLOW_PUBLIC_REPORT}" != true ]; then
      echo "::error::This repository is public, so the report (issue and job log) would be public too. Set allow-public-report: true if that is intended."
      exit 1
    fi
    out mode task
    out run true
    exit 0
    ;;

  pull_request)
    number="$(event .pull_request.number)"
    actor="$(event .pull_request.user.login)"
    mode=review
    [ "$(event .pull_request.draft)" != true ] || skip "the pull request is a draft"
    ;;

  issue_comment | pull_request_review_comment)
    number="$(event '.pull_request.number // .issue.number')"
    actor="$(event .comment.user.login)"
    mode=reply
    if [ "${GITHUB_EVENT_NAME}" = issue_comment ]; then
      [ "$(event '.issue.pull_request != null')" = true ] || { out run false; exit 0; }
      out comment-kind issues
    else
      out comment-kind pulls
    fi
    # Not a command for us: stay quiet, this is every ordinary comment.
    event .comment.body | grep -Eq '(^|[[:space:]])/(review|ask)([[:space:]]|$)' \
      || { out run false; exit 0; }
    [ "$(event .comment.user.type)" != Bot ] || skip "the comment was written by a bot"
    ;;

  *)
    skip "the ${GITHUB_EVENT_NAME} event is not supported"
    ;;
esac

# Forks and Dependabot runs get no secrets.
[ "${HAS_API_KEY}" = true ] || skip "no API key available to this run"

pr="$(gh api "repos/${GITHUB_REPOSITORY}/pulls/${number}")"
[ "$(jq -r .state <<< "${pr}")" = open ] || skip "the pull request is closed"
has_write "${actor}" || skip "${actor} does not have write access to this repository"

# A fork's code is written by someone without access. It is reviewed only when asked
# for, and then by a reviewer that can read it but cannot run anything (see run.sh).
if [ "$(jq -r '.head.repo.full_name // ""' <<< "${pr}")" != "${GITHUB_REPOSITORY}" ]; then
  [ "${ALLOW_FORK_PRS}" = true ] \
    || skip "the pull request comes from a fork (allow-fork-prs is off)"
  # A workspace that already exists means earlier steps may have run the fork's code.
  [ "${has_repo}" = false ] \
    || skip "pull requests from forks are reviewed only when the action checks out the repository itself"
  out untrusted true
fi

# Title and body stay out of the outputs: they are author-controlled text. The agent
# reads them with gh.
out pr "${number}"
out sha "$(jq -r .head.sha <<< "${pr}")"
out base "$(jq -r .base.ref <<< "${pr}")"
out mode "${mode}"
out run true
