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

# The key is in the reviewer's environment, and comments are not masked the way logs are.
if [ -n "${SFERENCE_API_KEY:-}" ] && grep -qF -- "${SFERENCE_API_KEY}" answer.md; then
  echo "::error::the reviewer's answer contained the API key; it was removed. Revoke the key."
  KEY="${SFERENCE_API_KEY}" perl -pi -e 's/\Q$ENV{KEY}\E/[removed]/g' answer.md
fi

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

# The reviewer has no GitHub token, so it lists its findings in a JSON block at the end
# of its answer. Post those as inline comments and keep the rest as the summary. A finding
# GitHub refuses (a line outside the diff, say) goes into the summary instead of being
# lost.
if [ "${MODE}" != task ]; then
  awk '/^```json[[:space:]]*$/ { start = NR } { line[NR] = $0 }
       END { if (start) for (i = start + 1; i <= NR && line[i] !~ /^```[[:space:]]*$/; i++) print line[i] }' \
    answer.md > findings.json
  if jq -e 'type == "array"' findings.json > /dev/null 2>&1; then
    awk '/^```json[[:space:]]*$/ { start = NR } { line[NR] = $0 }
         END { for (i = 1; i <= NR; i++) {
                 if (start && i >= start) { if (!closed) { if (i > start && line[i] ~ /^```[[:space:]]*$/) closed = 1; continue } }
                 print line[i] } }' answer.md > summary.md
    mv summary.md answer.md
    : > unposted.md
    count="$(jq 'length' findings.json)"
    for ((i = 0; i < count && i < 30; i++)); do
      path="$(jq -r ".[$i].path // empty" findings.json)"
      line="$(jq -r ".[$i].line // empty" findings.json)"
      body="$(jq -r ".[$i].body // empty" findings.json)"
      if [ -z "${path}" ] || [ -z "${body}" ]; then continue; fi
      if ! [[ "${line}" =~ ^[0-9]+$ ]] || ! gh api --method POST --silent \
        "repos/${GH_REPO}/pulls/${PR_NUMBER}/comments" \
        -f "body=${body}" -f "commit_id=${HEAD_SHA}" -f "path=${path}" \
        -F "line=${line}" -f side=RIGHT 2> /dev/null; then
        # shellcheck disable=SC2016 # the backticks are Markdown
        printf -- '- `%s:%s` %s\n' "${path}" "${line}" "${body}" >> unposted.md
      fi
    done
    if [ -s unposted.md ]; then
      { printf '\n\n'; cat unposted.md; } >> answer.md
    fi
  fi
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
