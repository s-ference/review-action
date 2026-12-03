#!/usr/bin/env bash
# Publishes the agent's final message: a pull request comment, or for a scheduled run
# the job summary and an issue.
set -euo pipefail

cd "${RUNNER_TEMP}"

# The text of the last model turn, when that turn is the one that ended the run.
jq -rRs '[split("\n")[] | fromjson?] as $events
  | ($events | map(select(.type == "step_finish")) | last) as $finish
  | if $finish.part.reason == "stop" then
      [$events[] | select(.type == "text" and .part.messageID == $finish.part.messageID)
        | .part.text | strings] | join("\n\n")
    else "" end' "${EVENTS}" > answer.md

# `opencode run` exits 0 when the last turn comes back empty; without this check the job
# would report success for a review that never happened.
if ! grep -q '[^[:space:]]' answer.md; then
  if [ -n "${PR_NUMBER}" ]; then
    gh pr comment "${PR_NUMBER}" --body \
      "Sference Review finished without a final message on \`${MODEL}\`, so there is no summary. The [run](${RUN_URL}) shows what it did."
  fi
  echo "::error::the reviewer exited without a final message"
  exit 1
fi

action_url="https://github.com/s-ference/review-action"
# shellcheck disable=SC2016 # the backticks are Markdown, not command substitution
header="$(printf '[Sference Review](%s) v%s · model `%s` · OpenCode v%s · [run](%s)' \
  "${action_url}" "$(cat "${GITHUB_ACTION_PATH}/VERSION")" "${MODEL}" "${OPENCODE_VERSION}" "${RUN_URL}")"
credit="Reviewed by an open-weight model on [Sference](https://sference.com) · [Feedback](${action_url}/issues)"

if [ "${MODE}" != task ]; then
  {
    printf '%s\n\n' "${header}"
    cat answer.md
    # shellcheck disable=SC2016
    printf '\n\n<sub>Comment `/review` to run again, or `/ask <question>` to ask about the diff. Leave it on a line for anything specific to that code.<br>%s</sub>\n' "${credit}"
  } > body.md
  gh pr comment "${PR_NUMBER}" --body-file body.md
  exit 0
fi

{
  printf '%s\n\n' "${header}"
  cat answer.md
  printf '\n\n<sub>%s</sub>\n' "${credit}"
} > body.md
cat body.md >> "${GITHUB_STEP_SUMMARY}"

# Nothing to track: the job summary is the record of a clean run.
if grep -m1 '[^[:space:]]' answer.md | grep -Eiq '^[^[:alnum:]]*no findings'; then
  echo "no findings; not opening an issue"
  exit 0
fi

title="${ISSUE_TITLE}"
if [ -z "${title}" ]; then
  if [ -z "${TASK_PROMPT}" ]; then title="Nightly security review"; else title="Scheduled review"; fi
fi

# One open issue per title, rewritten by each run; its edit history keeps older reports.
existing="$(gh issue list --state open --search "in:title \"${title}\"" --json number,title \
  | jq -r --arg title "${title}" 'map(select(.title == $title)) | .[0].number // empty')"
if [ -n "${existing}" ]; then
  gh issue edit "${existing}" --body-file body.md
  echo "updated issue #${existing}"
else
  gh issue create --title "${title}" --body-file body.md
fi
