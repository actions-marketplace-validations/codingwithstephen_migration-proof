#!/usr/bin/env bash
# Checks the migrations a pull request adds or changes, comments, and fails on unapproved dangers.
# File names come from the pull request, so they are only ever passed as quoted arguments.
set -euo pipefail
marker='<!-- migration-proof -->'

if [ -z "${MG_PR:-}" ]; then
  echo "::error::Run Migration Proof on pull_request events."
  exit 1
fi

prefix=${MG_PATH#./}
prefix=${prefix%/}
[ "$prefix" = "." ] && prefix=""

changed=$(gh api --paginate "repos/$GITHUB_REPOSITORY/pulls/$MG_PR/files" \
  --jq '.[] | select(.status != "removed") | .filename')

files=()
while IFS= read -r file; do
  [ -n "$file" ] && [ -f "$file" ] || continue
  [ -z "$prefix" ] || [[ $file == "$prefix"/* ]] || continue
  name=${file##*/}
  case ${name,,} in
    *.down.sql) continue ;;
    *.sql) [[ $name =~ ^U[0-9._]+__ ]] && continue ;;
    *.designer.cs | *modelsnapshot.cs) continue ;;
    *.cs) grep -q 'MigrationBuilder' -- "$file" || continue ;;
    *) continue ;;
  esac
  # "./" stops a name that starts with "-" being read as an option.
  files+=("./$file")
done <<<"$changed"

if [ ${#files[@]} -eq 0 ]; then
  echo "No EF Core or .sql migrations changed, so nothing was checked."
  exit 0
fi

options=(--markdown)
[ -n "${MG_PROVIDER:-}" ] && options+=(--provider "$MG_PROVIDER")
[ -n "${MG_DB:-}" ] && options+=(--db "$MG_DB")

[ -n "${MG_DB_AFTER:-}" ] && options+=(--after "$MG_DB_AFTER")
comments=$(mktemp)
options+=(--comments "$comments")

code=0
report=$(dotnet "$MG_DLL" "${files[@]}" "${options[@]}") || code=$?
# 2 means the check itself could not run.
[ "$code" -le 1 ] || exit "$code"
# A tool that failed to start also exits 1. Never treat that as findings someone can approve.
if [[ $report != "### Migration Proof"* ]]; then
  echo "::error::Migration Proof did not run."
  echo "$report"
  exit 2
fi

if [ "$code" -eq 1 ]; then
  labels=$(gh api "repos/$GITHUB_REPOSITORY/issues/$MG_PR/labels" --jq '.[].name')
  if grep -qxF -- "$MG_LABEL" <<<"$labels"; then
    report+=$'\n\n'"✅ Approved with the \`$MG_LABEL\` label."
    code=0
  else
    report+=$'\n\n'"Add the \`$MG_LABEL\` label to approve these changes."
  fi
fi

body="$marker"$'\n'"${report:0:60000}"
echo "$report" >>"${GITHUB_STEP_SUMMARY:-/dev/null}"

# Update our earlier comment rather than adding one per push. Forks get a read-only token.
{
  id=$(gh api --paginate "repos/$GITHUB_REPOSITORY/issues/$MG_PR/comments" \
    --jq ".[] | select(.user.type == \"Bot\" and (.body | startswith(\"$marker\"))) | .id" | head -n 1)
  if [ -n "$id" ]; then
    # Keep the boxes a reviewer has already ticked.
    old=$(gh api "repos/$GITHUB_REPOSITORY/issues/comments/$id" --jq .body)
    while IFS= read -r line; do
      line=${line%$'\r'}
      [[ $line == "- [x] "* ]] || continue
      item=${line#"- [x] "}
      body=${body//"- [ ] $item"/"- [x] $item"}
    done <<<"$old"
    gh api --method PATCH "repos/$GITHUB_REPOSITORY/issues/comments/$id" -f body="$body" >/dev/null
  else
    gh api --method POST "repos/$GITHUB_REPOSITORY/issues/$MG_PR/comments" -f body="$body" >/dev/null
  fi
} || echo "::warning::Could not comment on the pull request. The report is in the job summary."

# A comment on each line, saying why and how to fix. Later pushes update it rather than adding another.
if [ -n "${MG_SHA:-}" ] && [ -s "$comments" ]; then
  posted=$(gh api --paginate "repos/$GITHUB_REPOSITORY/pulls/$MG_PR/comments" \
    --jq '.[] | select(.user.type == "Bot" and (.body | test("^<!-- MG[0-9]+ -->"))) |
      {id, body, key: "\(.path):\(.line):\(.body | capture("^<!-- (?<r>MG[0-9]+) -->").r)"} | tojson') || posted=""
  # At most 30, dangerous first, to stay clear of GitHub's rate limits. The summary lists everything.
  while IFS= read -r comment; do
    key=$(jq -r '"\(.path):\(.line):\(.rule)"' <<<"$comment")
    text=$(jq -r '"<!-- \(.rule) -->\n" + .body' <<<"$comment")
    existing=$(jq -c --arg key "$key" 'select(.key == $key)' <<<"$posted" | head -n 1)
    if [ -n "$existing" ]; then
      [ "$(jq -r .body <<<"$existing")" = "$text" ] ||
        gh api --method PATCH "repos/$GITHUB_REPOSITORY/pulls/comments/$(jq -r .id <<<"$existing")" -f body="$text" >/dev/null 2>&1 ||
        echo "::notice::Could not update the comment on $key."
      continue
    fi
    jq --arg sha "$MG_SHA" --arg body "$text" '{path, line, side: "RIGHT", commit_id: $sha, body: $body}' <<<"$comment" |
      gh api --method POST "repos/$GITHUB_REPOSITORY/pulls/$MG_PR/comments" --input - >/dev/null 2>&1 ||
      echo "::notice::Could not comment on $key (the line may not be part of this change)."
  done < <(jq -c '.[:30][]' "$comments")
fi

exit "$code"
