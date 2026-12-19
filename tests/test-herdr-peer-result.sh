#!/usr/bin/env bash
set -euo pipefail
repo_root=$(git rev-parse --show-toplevel)
herdr_peer="$repo_root/config/claude/skills/herdr-peer/scripts/herdr-peer"
workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
git init -q "$workdir"
cd "$workdir"
printf '.kokatsu/\n' >.gitignore
mkdir -p .kokatsu/herdr-peer/task-one
result="$workdir/.kokatsu/herdr-peer/task-one/result.md"
cat >"$result" <<'RESULT'
# Result

task_id: task-one
kind: review
status: completed
unresolved_blocker_or_major: no

## Outcome

No findings.

## Verification

Read the diff.

## Limitations

Runtime not checked.

HERDRPEERRESULTEND:task-one
RESULT
cp "$result" "$workdir/valid.md"
HERDR_ENV=0 bash "$herdr_peer" check-result "${result%/*}" review | jq -e '.format == "valid" and .completion == "unverified"' >/dev/null
sed '/Read the diff./a\
```yaml\
task_id: example\
kind: implement\
status: partial\
```\
' "$workdir/valid.md" >"$result"
bash "$herdr_peer" check-result "${result%/*}" review | jq -e '.format == "valid"' >/dev/null
for mode in task kind status footer section empty duplicate symlink missing unresolved; do
  cp "$workdir/valid.md" "$result"
  case $mode in
  task) sed 's/task_id: task-one/task_id: other/' "$result" >"$workdir/bad" ;;
  kind) sed 's/kind: review/kind: implement/' "$result" >"$workdir/bad" ;;
  status) sed 's/status: completed/status: unknown/' "$result" >"$workdir/bad" ;;
  footer) sed '$d' "$result" >"$workdir/bad" ;;
  section) sed 's/## Verification/## Other/' "$result" >"$workdir/bad" ;;
  empty) sed '/Read the diff./d' "$result" >"$workdir/bad" ;;
  duplicate) sed '/task_id:/p' "$result" >"$workdir/bad" ;;
  unresolved) sed '/^unresolved_blocker_or_major:/d' "$result" >"$workdir/bad" ;;
  symlink)
    mv "$result" "$workdir/bad"
    ln -s "$workdir/bad" "$result"
    ;;
  missing) mv "$result" "$workdir/bad" ;;
  esac
  if [[ $mode != symlink && $mode != missing ]]; then mv "$workdir/bad" "$result"; fi
  if bash "$herdr_peer" check-result "${result%/*}" review >"$workdir/output" 2>&1; then
    echo "accepted invalid result: $mode" >&2
    exit 1
  fi
  [[ ! -L $result ]] || unlink "$result"
done

# Review findings: the "- F<n> [" lines in Outcome.
with_outcome() {
  # macOS の awk は -v の値に改行があると止まるので、複数行の本文は環境変数で渡す
  BODY=$1 awk -v unresolved="$2" '
    /^unresolved_blocker_or_major:/ { print "unresolved_blocker_or_major: " unresolved; next }
    $0 == "No findings." { print ENVIRON["BODY"]; next }
    { print }
  ' "$workdir/valid.md" >"$result"
}
expect_review() {
  local want=$1 body=$2 unresolved=$3
  with_outcome "$body" "$unresolved"
  if [[ $want == valid ]]; then
    bash "$herdr_peer" check-result "${result%/*}" review >/dev/null
  elif bash "$herdr_peer" check-result "${result%/*}" review >"$workdir/output" 2>&1; then
    printf 'accepted invalid review: %s\n' "$want" >&2
    exit 1
  else
    grep -qF -- "$want" "$workdir/output"
  fi
}
two=$'- F1 [major] src/a.sh:12 breaks quoting\n- F2 [nit] README.md:3 typo'
expect_review valid "$two" yes
expect_review valid $'- F1 fixed: verified in src/a.sh:12\n- F3 [minor] src/b.sh:4 new issue' no
expect_review 'needs a severity' '- F1 [critical] src/a.sh:12 bad severity' yes
expect_review 'needs a severity' '- F1 [major] src/a.sh breaks without a line' yes
expect_review 'needs a severity' '- F1 [major] src/a.sh:12oops symptom' yes
expect_review valid '- F1 [major] src/a.sh:12' yes
# A delta review restates an unresolved earlier finding in the finding format.
expect_review valid $'- F1 deferred: needs a design decision\n- F1 [major] src/a.sh:12 still breaks quoting' yes
expect_review 'no finding lines' '- F1 deferred: needs a design decision' yes
expect_review 'duplicate finding ID' $'- F1 [major] src/a.sh:1 one\n- F1 [minor] src/a.sh:2 two' yes
expect_review 'both present' $'- F1 [major] src/a.sh:1 one\nNo findings.' yes
expect_review 'no finding lines' 'Looks fine.' no
expect_review 'contradicts' 'No findings.' yes
expect_review 'invalid unresolved' 'No findings.' maybe

# Research and implementation results carry no findings to check.
sed -e 's/kind: review/kind: research/' -e '/^unresolved_blocker_or_major:/d' -e 's/No findings./Answer./' "$workdir/valid.md" >"$result"
bash "$herdr_peer" check-result "${result%/*}" research >/dev/null

# schema prints the layout check-result accepts once the choices are made.
for kind in research implement review; do
  bash "$herdr_peer" schema "${result%/*}" "$kind" >"$result"
  grep -qxF 'task_id: task-one' "$result"
  if bash "$herdr_peer" check-result "${result%/*}" "$kind" >/dev/null 2>&1; then
    printf 'an unfilled %s schema must not pass\n' "$kind" >&2
    exit 1
  fi
  awk -v kind="$kind" '
    /^status:/ { print "status: completed"; next }
    /^unresolved_blocker_or_major:/ { print "unresolved_blocker_or_major: no"; next }
    { print }
    $0 == "## Outcome" && kind == "review" { print ""; print "No findings." }
  ' "$result" >"$workdir/filled"
  mv "$workdir/filled" "$result"
  bash "$herdr_peer" check-result "${result%/*}" "$kind" >/dev/null
done
if bash "$herdr_peer" schema "${result%/*}" other >/dev/null 2>&1; then
  echo 'schema accepted an unknown kind' >&2
  exit 1
fi

printf 'peer result: valid file, ten invalid cases, review findings, and schema passed\n'
