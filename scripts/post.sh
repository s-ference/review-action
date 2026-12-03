#!/usr/bin/env bash
# Publishes the agent's final message: a pull request comment, or for a scheduled run
# the job summary and an issue.
set -euo pipefail

cd "${RUNNER_TEMP}"

# The answer is the text of the last model turn, when that turn is the one that ended the
# run. The reviewer has no GitHub token, so on a pull request it lists its findings in a
# JSON block; they are posted as inline comments below and the rest is the summary. The
# block is taken from the last message that has one, which is not always the last turn:
# a model sometimes adds a closing remark after its review.
jq -Rs --arg mode "${MODE}" '
  def findings:
    ([match("```json[ \\t]*\\n(?<j>[\\s\\S]*?)\\n```"; "g")] | last) as $m
    | if $m == null then null else
        (try ($m.captures[0].string | fromjson) catch null) as $list
        | if ($list | type) == "array" and ($list | length) > 0
             and ($list | all(type == "object" and (.path | type) == "string"
                              and (.body | type) == "string"))
          then {list: $list, offset: $m.offset, length: $m.length} else null end
      end;
  [split("\n")[] | fromjson?] as $events
  | ($events | map(select(.type == "step_finish")) | last) as $finish
  | (reduce ($events[] | select(.type == "text") | {id: .part.messageID, text: (.part.text // "")}) as $t
      ([]; if length > 0 and .[-1].id == $t.id then .[-1].text += "\n\n" + $t.text else . + [$t] end)) as $messages
  | (if $finish.part.reason == "stop"
     then ($messages | map(select(.id == $finish.part.messageID)) | last | .text) // ""
     else "" end) as $final
  | ([$messages[] | select(.text | findings != null)] | last) as $review
  | if $mode == "task" or $final == "" or $review == null then {answer: $final, findings: []}
    else ($review.text | findings) as $f
      | {answer: ($review.text[0:$f.offset] + $review.text[($f.offset + $f.length):]),
         findings: $f.list}
    end' "${EVENTS}" > result.json
# The key is in the reviewer's environment, and comments are not masked the way logs are.
if [ -n "${SFERENCE_API_KEY:-}" ] && grep -qF -- "${SFERENCE_API_KEY}" result.json; then
  echo "::error::the reviewer's answer contained the API key; it was removed. Revoke the key."
  KEY="${SFERENCE_API_KEY}" perl -pi -e 's/\Q$ENV{KEY}\E/[removed]/g' result.json
fi
jq -r .answer result.json > answer.md
jq .findings result.json > findings.json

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

# A finding GitHub refuses (a line outside the diff, say) goes into the summary instead of
# being lost.
: > unposted.md
count="$(jq 'length' findings.json)"
for ((i = 0; i < count; i++)); do
  path="$(jq -r ".[$i].path" findings.json)"
  line="$(jq -r ".[$i].line // empty" findings.json)"
  body="$(jq -r ".[$i].body" findings.json)"
  # At most 30 inline comments; the rest stay in the summary.
  if [ "${i}" -ge 30 ] || ! [[ "${line}" =~ ^[0-9]+$ ]] || ! gh api --method POST --silent \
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
