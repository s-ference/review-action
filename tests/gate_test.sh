#!/usr/bin/env bash
# Checks who gate.sh lets start a run. Usage: bash tests/gate_test.sh
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
mkdir "${work}/bin"
cp "${root}/tests/fake-gh" "${work}/bin/gh"
chmod +x "${work}/bin/gh"
# A workspace the workflow checked out itself, before calling the action.
git init -q "${work}/checkout"

failures=0

# check NAME EVENT PAYLOAD EXPECT [VAR=value ...]
# EXPECT is "run:<mode>", "run:<mode>:untrusted" (a fork, reviewed without a shell),
# "skip", or "error".
check() {
  local name="$1" event="$2" payload="$3" expect="$4"
  shift 4
  echo "${payload}" > "${work}/event.json"
  : > "${work}/output"
  env PATH="${work}/bin:${PATH}" GITHUB_REPOSITORY=example/demo GITHUB_WORKSPACE="${work}" \
    GITHUB_EVENT_NAME="${event}" GITHUB_EVENT_PATH="${work}/event.json" \
    GITHUB_OUTPUT="${work}/output" HAS_API_KEY=true ALLOW_PUBLIC_REPORT=false \
    ALLOW_FORK_PRS=false "$@" \
    bash "${root}/scripts/gate.sh" > /dev/null 2>&1
  local status=$? got
  if [ "${status}" -ne 0 ]; then
    got=error
  elif grep -qx 'run=true' "${work}/output"; then
    got="run:$(sed -n 's/^mode=//p' "${work}/output")"
    if grep -qx 'untrusted=true' "${work}/output"; then got="${got}:untrusted"; fi
  else
    got=skip
  fi
  if [ "${got}" = "${expect}" ]; then
    echo "ok    ${name}"
  else
    echo "FAIL  ${name}: expected ${expect}, got ${got}"
    failures=$((failures + 1))
  fi
}

pr='{"pull_request":{"number":7,"draft":false,"user":{"login":"alice"}}}'
draft='{"pull_request":{"number":7,"draft":true,"user":{"login":"alice"}}}'
comment() {
  printf '{"issue":{"number":7,"pull_request":{}},"comment":{"body":"%s","user":{"login":"bob","type":"%s"}}}' \
    "$1" "${2:-User}"
}
inline='{"pull_request":{"number":7},"comment":{"body":"/ask is this safe","user":{"login":"bob","type":"User"}}}'
on_issue='{"issue":{"number":7},"comment":{"body":"/review","user":{"login":"bob","type":"User"}}}'

check "pull request from a writer"        pull_request "${pr}" run:review FAKE_PERMISSION=write
check "pull request from an admin"        pull_request "${pr}" run:review FAKE_PERMISSION=admin
check "draft pull request"                pull_request "${draft}" skip FAKE_PERMISSION=write
check "pull request from a fork"          pull_request "${pr}" skip FAKE_PERMISSION=write FAKE_HEAD_REPO=evil/demo
check "no API key"                        pull_request "${pr}" skip HAS_API_KEY=false FAKE_PERMISSION=write
check "author with read access"           pull_request "${pr}" skip FAKE_PERMISSION=read
check "author the API does not know"      pull_request "${pr}" skip
check "pull_request_target is refused"    pull_request_target "${pr}" error FAKE_PERMISSION=write

check "/review from a writer"             issue_comment "$(comment 'please /review')" run:reply FAKE_PERMISSION=write
check "/ask from an outsider"             issue_comment "$(comment '/ask why?')" skip FAKE_PERMISSION=read
check "ordinary comment"                  issue_comment "$(comment 'see /reviewers')" skip FAKE_PERMISSION=admin
check "command from a bot"                issue_comment "$(comment '/review' Bot)" skip FAKE_PERMISSION=admin
check "comment on an issue"               issue_comment "${on_issue}" skip FAKE_PERMISSION=admin
check "comment on a closed pull request"  issue_comment "$(comment '/review')" skip FAKE_PERMISSION=admin FAKE_STATE=closed
check "fork, /review, forks allowed"      issue_comment "$(comment '/review')" run:reply:untrusted FAKE_PERMISSION=write FAKE_HEAD_REPO=evil/demo ALLOW_FORK_PRS=true
check "fork, /review, forks not allowed"  issue_comment "$(comment '/review')" skip FAKE_PERMISSION=write FAKE_HEAD_REPO=evil/demo
check "fork, workflow did the checkout"   issue_comment "$(comment '/review')" skip FAKE_PERMISSION=write FAKE_HEAD_REPO=evil/demo ALLOW_FORK_PRS=true GITHUB_WORKSPACE="${work}/checkout"
check "fork, outsider asks"               issue_comment "$(comment '/review')" skip FAKE_PERMISSION=read FAKE_HEAD_REPO=evil/demo ALLOW_FORK_PRS=true
check "inline /ask from a writer"         pull_request_review_comment "${inline}" run:reply FAKE_PERMISSION=write

check "schedule on a private repository"  schedule '{}' run:task
check "schedule on a public repository"   schedule '{}' error FAKE_PRIVATE=false
check "public repository, report allowed" schedule '{}' run:task FAKE_PRIVATE=false ALLOW_PUBLIC_REPORT=true
check "schedule without an API key"       schedule '{}' error HAS_API_KEY=false
check "unsupported event"                 push '{}' skip

if [ "${failures}" -gt 0 ]; then
  echo "${failures} failed"
  exit 1
fi
echo "all passed"
