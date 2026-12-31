#!/usr/bin/env bash
# Smoke tests for the bash scripts, using fake `codex` and `agy` CLIs on PATH.
# No network, no real models.
#   bash tests/run-tests.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$ROOT/plugins/sparring/skills"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0 fail=0
ok()    { echo "  ok    $1"; pass=$((pass + 1)); }
bad()   { echo "  FAIL  $1"; fail=$((fail + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

APPROVE='{"verdict":"approve","summary":"s","issues":[],"withdrawn":["R1"]}'
CHANGES='{"verdict":"changes_requested","summary":"s","issues":[{"id":"R1","severity":"blocking","location":"a.py:1","comment":"c","suggestion":""}],"withdrawn":[]}'
ANSWER='{"answer":"x is never reassigned","confidence":"high","findings":[{"id":"C1","location":"a.py:1","claim":"c","evidence":"e"}],"unchecked":[]}'
REPLY='{"verdict":"agree","comment":"c","points":[{"id":"C1","status":"stands","comment":"c"}]}'
mkdir -p "$T/bin" "$T/proj"

# Fake codex: records its arguments, writes a review to the -o file.
cat > "$T/bin/codex" <<EOF
#!/usr/bin/env bash
[[ "\${1:-}" == --version ]] && { echo "codex-cli 0.0.0-fake"; exit 0; }
[[ "\${1:-} \${2:-}" == "login status" ]] && { echo "Logged in using ChatGPT"; exit "\${FAKE_LOGIN_EXIT:-0}"; }
printf '%s\n' "\$@" > "\$FAKE_ARGS"
[[ -n "\${FAKE_TOUCH:-}" ]] && echo touched >> "\$FAKE_TOUCH"
[[ -n "\${FAKE_CREATE:-}" ]] && echo created > "\$FAKE_CREATE"
[[ -n "\${FAKE_DELETE:-}" ]] && rm -f "\$FAKE_DELETE"
[[ -n "\${FAKE_SLEEP:-}" ]] && sleep "\$FAKE_SLEEP"
# Where it ran, and what it saw there: a.py's last line, .sparring's entries, branch count.
pwd -P > "\$FAKE_ARGS.ccwd"
[[ ! -e .sparring/challenge/conclusion.md ]] || : > "\$FAKE_ARGS.sawconclusion"
printf '%s|%s|%s' "\$(tail -n 1 a.py 2>/dev/null)" "\$(ls -A .sparring 2>/dev/null | tr '\n' ' ')" \
  "\$(git for-each-ref refs/heads refs/remotes 2>/dev/null | wc -l | tr -d ' ')" > "\$FAKE_ARGS.ccopy"
echo "model: gpt-fake" >&2; printf 'tokens used\n1,234\n' >&2   # what codex exec logs
out=""; while ((\$#)); do [[ "\$1" == -o ]] && out="\$2"; shift; done
if [[ "\$out" == *answer.json ]]; then   # challenge
  if [[ -n "\${FAKE_ANSWER:-}" ]]; then printf '%s\n' "\$FAKE_ANSWER" > "\$out"
  elif [[ "\$out" == *round-2.* ]]; then echo '$REPLY' > "\$out"; else echo '$ANSWER' > "\$out"; fi
elif [[ -n "\${FAKE_REVIEW:-}" ]]; then printf '%s\n' "\$FAKE_REVIEW" > "\$out"
elif [[ "\$out" == *round-1.review* ]]; then echo '$CHANGES' > "\$out"; else echo '$APPROVE' > "\$out"; fi
EOF
# Fake agy: records its arguments, prints a JSON envelope with structured_output.
cat > "$T/bin/agy" <<EOF
#!/usr/bin/env bash
[[ "\${1:-}" == --version ]] && { echo "agy 1.2.4-fake"; exit 0; }
[[ "\${2:-}" == "Reply with only the word ok."* ]] && { echo "\${FAKE_AGY_PROBE-ok}"; exit "\${FAKE_AGY_PROBE_EXIT:-0}"; }
[[ "\${1:-}" == models ]] && { echo "Fetching available models..." >&2; printf '%s\t%s\n' gemini-4-neon-high "Gemini Neon (High)" gemini-4-neon-low "Gemini Neon (Low)" gemini-4-carbon-high "Gemini Carbon (High)" gemini-pro-orchestrator-neon "Orchestrator (Neon)"; exit 0; }
FAKE_ARGS="\${FAKE_AGY_ARGS:-\$FAKE_ARGS}"   # its own file when it runs next to codex
printf '%s\n' "\$@" > "\$FAKE_ARGS"
# Like the real agy, refuse a model name that is not one of its ids.
for bad in neon gemini-4 xenon; do
  [[ " \$* " == *" --model \$bad "* ]] && { echo "error: invalid model selection (--model \"\$bad\")" >&2; exit 1; }
done
# Where it ran, and what that folder held: a.py's last line, new_file.py, b.py (for +run).
pwd -P > "\$FAKE_ARGS.cwd"
printf '%s|%s|%s' "\$(tail -n 1 a.py 2>/dev/null)" "\$([[ -f new_file.py ]] && echo new)" "\$([[ -f b.py ]] && echo b)" > "\$FAKE_ARGS.copy"
[[ -n "\${FAKE_AGY_TOUCH:-}" ]] && echo touched >> "\$FAKE_AGY_TOUCH"
# FAKE_AGY_DENY=<counter file>: the first FAKE_AGY_DENY_TIMES calls (default 1) ask for a
# shell command (or, with FAKE_AGY_DENY_ACTION=read_file, a file outside the project), which
# plan mode denies, so they return no verdict.
if [[ -n "\${FAKE_AGY_DENY:-}" ]]; then
  n="\$(cat "\$FAKE_AGY_DENY" 2>/dev/null || echo 0)"; echo "\$((n + 1))" > "\$FAKE_AGY_DENY"
  if ((n < \${FAKE_AGY_DENY_TIMES:-1})); then
    echo "{\"conversation_id\":\"fake-deny\",\"status\":\"SUCCESS\",\"response\":\"\",\"usage\":{\"total_tokens\":5},\"denied_actions\":[{\"action\":\"\${FAKE_AGY_DENY_ACTION:-command}\",\"display_name\":\"X\"}]}"
    exit 0
  fi
fi
out='$APPROVE'
[[ "\$2" == *"check a question"* ]] && out='$ANSWER'
[[ "\$2" == *"check a question"*"This is round 2"* ]] && out='$REPLY'
[[ -n "\${FAKE_AGY_OUT:-}" ]] && out="\$FAKE_AGY_OUT"
echo "{\"conversation_id\":\"fake-conv-1\",\"status\":\"SUCCESS\",\"response\":\"...\",\"structured_output\":\$out,\"usage\":{\"total_tokens\":1}}"
EOF
chmod +x "$T/bin/codex" "$T/bin/agy"
export PATH="$T/bin:$PATH" FAKE_ARGS="$T/args"
REVIEW="$S/run/scripts/review.sh"
CHECK="$S/check/scripts/check-prereqs.sh"

cd "$T/proj"
git init -q && git config user.email t@example.com && git config user.name t
echo "x = 1" > a.py && echo "z = 0" > b.py && git add -A && git commit -qm init
git remote add origin git@gitlab.com:me/proj.git

echo "check-prereqs.sh"
out="$("$CHECK" </dev/null)"; code=$?
check "reports ready"                      '[[ $code -eq 0 && "$out" == *"RESULT: ready"* ]]'
check "lists both reviewers"               '[[ "$out" == *"READY_REVIEWERS: codex agy"* ]]'
check "suggests glab for a GitLab remote"  '[[ "$out" == *glab* ]]'
out="$(FAKE_LOGIN_EXIT=1 "$CHECK" --need codex </dev/null)"; code=$?
check "needed codex not signed in fails"   '[[ $code -eq 1 && "$out" == *"missing codex-login"* ]]'
out="$(FAKE_LOGIN_EXIT=1 "$CHECK" </dev/null)"; code=$?
check "any one reviewer is enough"         '[[ $code -eq 0 && "$out" == *"READY_REVIEWERS: agy"* ]]'
out="$("$CHECK" --deep </dev/null)"; code=$?
check "deep: agy signed in"                '[[ $code -eq 0 && "$out" == *"signed in (test prompt"* && "$out" == *"READY_REVIEWERS: codex agy"* ]]'
out="$(FAKE_AGY_PROBE="Error: authentication required" FAKE_AGY_PROBE_EXIT=1 "$CHECK" --deep --need agy </dev/null)"; code=$?
check "deep: agy not signed in fails"      '[[ $code -eq 1 && "$out" == *"missing agy-login"* && "$out" == *"authentication required"* ]]'
out="$(FAKE_AGY_PROBE="no token" "$CHECK" --deep --need agy </dev/null)"; code=$?
check "deep: an answer other than ok fails" '[[ $code -eq 1 && "$out" == *"missing agy-login"* ]]'
check "ready says only the user starts run" '[[ "$("$CHECK" </dev/null)" == *"NEXT: only the user"* ]]'
out="$(FAKE_AGY_PROBE_EXIT=1 FAKE_AGY_PROBE="auth required" "$REVIEW" init codex,agy </dev/null 2>&1)"; code=$?
check "init with agy checks its sign-in"   '[[ $code -eq 5 && "$out" == *"missing agy-login"* ]]'
out="$(FAKE_AGY_PROBE_EXIT=1 "$REVIEW" init codex </dev/null 2>&1)"; code=$?
check "init without agy skips that check"  '[[ $code -eq 0 ]]'

echo "review.sh with codex"
out="$("$REVIEW" init codex,agy </dev/null 2>&1)"
check "init records base"                  '[[ -s .sparring/base && "$out" == *base:* ]]'
check "state dir ignores itself"           '[[ -z "$(git status --porcelain -- .sparring)" ]]'
echo "Add y." > .sparring/task.md
echo "y = 2" >> a.py && echo "print(1)" > new_file.py

out="$("$REVIEW" review 1 codex default medium </dev/null)"
check "round 1 returns JSON verdict"       '[[ "$out" == *changes_requested* ]]'
check "diff includes untracked files"      'grep -q new_file.py .sparring/round-1.diff'
check "read-only sandbox"                  'grep -qx read-only "$FAKE_ARGS"'
check "output schema passed"               'grep -q review.schema.json "$FAKE_ARGS"'
check "effort passed"                      'grep -qx model_reasoning_effort=medium "$FAKE_ARGS"'
check "default model sends no -m"          '! grep -qx -- -m "$FAKE_ARGS"'
"$REVIEW" review 1 codex default max </dev/null >/dev/null
check "max maps to xhigh for codex"        'grep -qx model_reasoning_effort=xhigh "$FAKE_ARGS"'

echo "R1: REBUTTED - not needed" > .sparring/round-1.response.md
out="$("$REVIEW" review 2 codex gpt-test high .sparring/round-1.response.md </dev/null)"
check "round 2 approves"                   '[[ "$out" == *approve* ]]'
check "explicit model sends -m"            'grep -qx gpt-test "$FAKE_ARGS"'
check "round 2 sees previous review"       'grep -q "previous review is in .sparring/round-1.review.json" "$FAKE_ARGS"'
check "round 2 sees the response"          'grep -q "round-1.response.md" "$FAKE_ARGS"'
check "round 2 is told to keep ids"        'grep -q "keeps its old id" "$FAKE_ARGS"'

echo "review.sh with agy"
"$REVIEW" review 1 codex default medium </dev/null >/dev/null   # restore a round-1 review to tiebreak on
out="$("$REVIEW" review --tiebreak 1 agy gemini-x minimal .sparring/round-1.response.md </dev/null)"
check "agy verdict unwrapped"              '[[ "$out" == *"\"verdict\""* && "$out" != *structured_output* ]]'
check "agy plan mode + sandbox"            'grep -qx plan "$FAKE_ARGS" && grep -qx -- --sandbox "$FAKE_ARGS"'
check "agy json schema passed"             'grep -qx -- --json-schema "$FAKE_ARGS"'
check "minimal maps to low for agy"        'grep -qx low "$FAKE_ARGS"'
check "agy model passed"                   'grep -qx gemini-x "$FAKE_ARGS"'
check "tiebreak prompt"                    'grep -q "independent THIRD reviewer" .sparring/round-1.tiebreak.prompt.txt'
check "tiebreak sees the rebuttals"        'grep -q "rebuttals, by issue id, are in .sparring/round-1.response.md" .sparring/round-1.tiebreak.prompt.txt'
check "tiebreak saved separately"          '[[ -s .sparring/round-1.tiebreak.review.json ]]'
check "agy is told not to run commands"    'grep -q "shell commands are not available here" "$FAKE_ARGS"'

echo "reviews.tsv"
check "has a header"                       '[[ "$(head -n 1 .sparring/reviews.tsv)" == $'"'"'round\tkind\ttool\tmodel\teffort\tseconds\ttokens\tattempts\tresult'"'"' ]]'
check "codex: model and tokens from its log" 'grep -qP "^1\treview\tcodex\tgpt-fake\tmedium\t[0-9]+\t1234\t1\tok$" .sparring/reviews.tsv'
check "every call is a line"               '[[ $(grep -c . .sparring/reviews.tsv) -eq 6 ]]'
check "agy: requested model, its tokens"   'grep -qP "^1\ttiebreak\tagy\tgemini-x\tminimal\t[0-9]+\t1\t1\tok$" .sparring/reviews.tsv'
out="$("$REVIEW" review 2 codex default medium .sparring/round-1.response.md 2>&1 >/dev/null </dev/null)"
check "prints a reviewer line"             '[[ "$out" == *"reviewer: codex, model gpt-fake, effort medium"*"tokens 1234, ok"* ]]'

echo "agy asking for a shell command"
rm -f "$T/deny"
out="$(FAKE_AGY_DENY="$T/deny" "$REVIEW" review --tiebreak 1 agy default low .sparring/round-1.response.md 2>&1 </dev/null)"; code=$?
check "retried once, then a verdict"       '[[ $code -eq 0 && "$(cat "$T/deny")" == 2 ]] && grep -q "retrying once without commands" .sparring/round-1.tiebreak.agy.log'
check "the retry is told why"              'grep -q "previous attempt asked for a shell command" "$FAKE_ARGS"'
check "attempts and summed tokens recorded" 'tail -n 1 .sparring/reviews.tsv | grep -qP "\tagy\tdefault\tlow\t[0-9]+\t6\t2\tok$"'
check "reviewer line shows the retry"      '[[ "$out" == *"tokens 6, 2 attempts, ok"* ]]'
rm -f "$T/deny"
out="$(FAKE_AGY_DENY="$T/deny" FAKE_AGY_DENY_TIMES=9 "$REVIEW" review --tiebreak 1 agy default low .sparring/round-1.response.md 2>&1 </dev/null)"; code=$?
check "denied twice: fails, no third try"  '[[ $code -eq 4 && "$(cat "$T/deny")" == 2 ]]'
check "the failure is recorded"            'tail -n 1 .sparring/reviews.tsv | grep -qP "\t2\tfailed$"'

echo "agy reading a file outside the project"
check "agy is told to stay in the project" 'grep -q "only files inside this project folder" "$FAKE_ARGS"'
# agy's transcript names the denied file in JSON, so a Windows path has doubled backslashes.
mkdir -p "$T/denyhome/brain/fake-deny/.system_generated/logs"
printf '%s\n' '{"error": "user denied permission for read_file(D:\\proj\\.git\\logs\\HEAD)\nDo not attempt"}' \
  > "$T/denyhome/brain/fake-deny/.system_generated/logs/transcript_full.jsonl"
rm -f "$T/deny"
out="$(SPARRING_AGY_HOME="$T/denyhome" FAKE_AGY_DENY="$T/deny" FAKE_AGY_DENY_ACTION=read_file "$REVIEW" review --tiebreak 1 agy default low .sparring/round-1.response.md 2>&1 </dev/null)"; code=$?
check "read denied: retried, then a verdict" '[[ $code -eq 0 && "$(cat "$T/deny")" == 2 ]] && grep -q "which plan mode denies; retrying once with project files only" .sparring/round-1.tiebreak.agy.log'
check "the log names the denied file"      'grep -qF "denied reading D:\proj\.git\logs\HEAD (outside" .sparring/round-1.tiebreak.agy.log'
check "the read retry is told why"         'grep -q "tried to read a file outside this project folder" "$FAKE_ARGS"'
rm -f "$T/deny"
out="$(FAKE_AGY_DENY="$T/deny" FAKE_AGY_DENY_ACTION=read_file FAKE_AGY_DENY_TIMES=9 "$REVIEW" review --tiebreak 1 agy default low .sparring/round-1.response.md 2>&1 </dev/null)"; code=$?
check "read denied twice: fails with the fix" '[[ $code -eq 4 ]] && grep -q "agy can read only project files outside .git" .sparring/round-1.tiebreak.agy.log'
"$REVIEW" review --tiebreak 1 agy gemini-x minimal .sparring/round-1.response.md </dev/null >/dev/null   # put the tiebreak back

echo "agy model name that is not an id"
out="$("$REVIEW" review --tiebreak 1 agy neon high .sparring/round-1.response.md 2>&1 </dev/null)"; code=$?
check "agy short model name: the one id at that effort runs" '[[ $code -eq 0 ]] && grep -qx gemini-4-neon-high "$FAKE_ARGS" && grep -q "running gemini-4-neon-high" .sparring/round-1.tiebreak.agy.log'
out="$("$REVIEW" review --tiebreak 1 agy gemini-4 high .sparring/round-1.response.md 2>&1 </dev/null)"; code=$?
check "agy ambiguous model name: fails, lists the ids" '[[ $code -ne 0 ]] && grep -q "Ids with that name: gemini-4-neon-high gemini-4-neon-low gemini-4-carbon-high" .sparring/round-1.tiebreak.agy.log'
out="$("$REVIEW" review --tiebreak 1 agy xenon high .sparring/round-1.response.md 2>&1 </dev/null)"; code=$?
check "agy unknown model name: fails, says so" '[[ $code -ne 0 ]] && grep -q "lists no model with" .sparring/round-1.tiebreak.agy.log'
"$REVIEW" review --tiebreak 1 agy gemini-x minimal .sparring/round-1.response.md </dev/null >/dev/null   # put the tiebreak back

echo "agy+run (disposable copy)"
rm b.py   # a deleted tracked file must be missing in the copy too
out="$(FAKE_AGY_TOUCH=a.py "$REVIEW" review --tiebreak 1 agy+run default low .sparring/round-1.response.md 2>&1 </dev/null)"; code=$?
git checkout -q -- b.py
copy_dir="$(cat "$FAKE_ARGS.cwd")"
check "+run: verdict, real tree untouched" '[[ $code -eq 0 && "$(tail -n 1 a.py)" != touched ]]'
check "+run: ran in a copy, not the project" '[[ "$copy_dir" != "$(pwd -P)" && "$copy_dir" == */sparring-copy.*/project ]]'
check "+run: copy had the developer's files" '[[ "$(cat "$FAKE_ARGS.copy")" == "y = 2|new|" ]]'
check "+run: no plan mode, no no-commands note" '! grep -qx plan "$FAKE_ARGS" && ! grep -q "shell commands are not available" "$FAKE_ARGS"'
check "+run: prompt says it is a copy"     'grep -q "disposable copy of the project" .sparring/round-1.tiebreak.prompt.txt'
check "+run: copy removed afterwards"      '[[ -n "$copy_dir" && ! -d "$copy_dir" ]]'
check "+run: recorded as agy+run"          'tail -n 1 .sparring/reviews.tsv | grep -qP "^1\ttiebreak\tagy\+run\tdefault\tlow\t"'
rm -f "$FAKE_ARGS.cwd"   # so a review that fails early cannot pass on the copy's folder
out="$("$REVIEW" review 1 agy default low 2>&1 </dev/null)"; code=$?
check "plain agy: review ok"               '[[ $code -eq 0 ]] || { echo "exit $code: $out" | tail -n 5 >&2; false; }'
check "plain agy still in the project, plan mode" '[[ "$(cat "$FAKE_ARGS.cwd" 2>/dev/null)" == "$(pwd -P)" ]] && grep -qx plan "$FAKE_ARGS"'
"$REVIEW" review 1 codex default medium </dev/null >/dev/null   # put round 1 back

echo "safety"
before_a="$(cat a.py)"
FAKE_TOUCH=a.py FAKE_CREATE=junk.txt FAKE_DELETE=new_file.py "$REVIEW" review 3 codex default low </dev/null >/dev/null 2>"$T/err"; code=$?
check "reviewer editing files exits 6"     '[[ $code -eq 6 ]]'
check "exit 6 names the restore command"   'grep -q "restore 3" "$T/err"'
check "snapshot leaves the index alone"    '[[ -z "$(git diff --cached --name-only)" ]]'
"$REVIEW" restore 3 </dev/null >/dev/null 2>&1; code=$?
check "restore succeeds"                   '[[ $code -eq 0 ]]'
check "restore undoes an edit"             '[[ "$(cat a.py)" == "$before_a" ]]'
check "restore brings back a deleted file" '[[ -f new_file.py ]]'
check "restore removes a created file"     '[[ ! -e junk.txt ]]'
"$REVIEW" restore 99 </dev/null >/dev/null 2>&1; code=$?
check "restore without snapshot fails"     '[[ $code -eq 2 ]]'
mkdir -p "sub dir" && printf 'one\r\ntwo\r\n' > "sub dir/crlf ü.txt"
crlf_sum="$(git hash-object --no-filters "sub dir/crlf ü.txt")"
FAKE_TOUCH="sub dir/crlf ü.txt" FAKE_DELETE=b.py FAKE_CREATE="sub dir/junk.txt" \
  "$REVIEW" review 3 codex default low </dev/null >/dev/null 2>&1; code=$?
check "second reviewer edit exits 6"       '[[ $code -eq 6 ]]'
"$REVIEW" restore 3 </dev/null >"$T/rout" 2>&1; code=$?
check "restore keeps CRLF bytes exactly"   '[[ $code -eq 0 && "$(git hash-object --no-filters "sub dir/crlf ü.txt")" == "$crlf_sum" ]]'
check "restore brings back an untouched file" '[[ "$(cat b.py)" == "z = 0" ]]'
check "restore removes a file in a subdir" '[[ ! -e "sub dir/junk.txt" ]]'
rm -rf "sub dir"
"$REVIEW" review 3 nosuchtool default low </dev/null >/dev/null 2>&1; code=$?
check "rejects an unknown tool"            '[[ $code -ne 0 ]]'
"$REVIEW" review 3 codex default turbo </dev/null >/dev/null 2>&1; code=$?
check "rejects a bad effort"               '[[ $code -ne 0 ]]'
"$REVIEW" review 3 codex "bad model;rm" low </dev/null >/dev/null 2>&1; code=$?
check "rejects a bad model name"           '[[ $code -ne 0 ]]'

echo "verdict validation"
out="$(FAKE_REVIEW='{"verdict":"approve","summary":"s","issues":[{"id":"R9","severity":"blocking","location":"x","comment":"c","suggestion":""}],"withdrawn":[]}' "$REVIEW" review 3 codex default low </dev/null 2>/dev/null)"
check "approve with blocking is downgraded" '[[ "$out" == *changes_requested* && "$out" == *"approve changed"* ]]'
FAKE_REVIEW='{"verdict":"maybe","issues":[],"withdrawn":[]}' "$REVIEW" review 3 codex default low </dev/null >/dev/null 2>&1; code=$?
check "bad verdict value exits 4"          '[[ $code -eq 4 ]]'
FAKE_REVIEW='not json, but "verdict"' "$REVIEW" review 3 codex default low </dev/null >/dev/null 2>&1; code=$?
check "non-JSON output exits 4"            '[[ $code -eq 4 ]]'
out="$(FAKE_REVIEW='{"verdict":"approve","summary":"s","issues":[{"id":"N1","severity":"nit","location":"x","comment":"c","suggestion":""}],"withdrawn":[]}' "$REVIEW" review 3 codex default low </dev/null 2>/dev/null)"
check "approve with only nits stays"       '[[ "$out" == *approve* && "$out" != *changes_requested* ]]'

echo "timeout"
start=$SECONDS
FAKE_SLEEP=30 "$REVIEW" review --timeout 2 3 codex default low </dev/null >/dev/null 2>&1; code=$?
check "slow reviewer exits 7"              '[[ $code -eq 7 ]]'
check "and is stopped promptly"            '(( SECONDS - start < 15 ))'
"$REVIEW" review --timeout abc 3 codex default low </dev/null >/dev/null 2>&1; code=$?
check "rejects a bad timeout"              '[[ $code -ne 0 && $code -ne 7 ]]'

echo "file names and modes"
printf 'print(3)\n' > "naïve file.py"
"$REVIEW" review 3 codex default low </dev/null >/dev/null 2>&1
check "non-ASCII untracked name in diff"   'grep -q "b/naïve file.py" .sparring/round-3.diff'
rm -f "naïve file.py"
cp -r "$ROOT/plugins" "$T/plugins-noexec"
find "$T/plugins-noexec" -name '*.sh' -exec chmod -x {} +
NOEXEC="$T/plugins-noexec/sparring/skills/run/scripts/review.sh"
out="$(FAKE_LOGIN_EXIT=1 bash "$NOEXEC" init codex </dev/null 2>&1)"; code=$?
check "check runs without exec bit"        '[[ $code -eq 5 ]]'
bash "$NOEXEC" review 3 codex default low </dev/null >/dev/null 2>&1; code=$?
check "adapter runs without exec bit"      '[[ $code -eq 0 ]]'

git checkout -q -- . && rm -f new_file.py
"$REVIEW" review 3 codex default low </dev/null >/dev/null 2>&1; code=$?
check "no changes exits 3"                 '[[ $code -eq 3 ]]'
check "index left clean"                   '[[ -z "$(git status --porcelain)" ]]'

echo "new run"
out="$("$REVIEW" init codex,agy+run </dev/null 2>&1)"; code=$?
check "init accepts agy+run"               '[[ $code -eq 0 ]]'
check "init moves the old run aside"       '[[ "$out" == *"previous run moved"* && -f .sparring/previous/round-1.review.json ]]'
check "init moves reviews.tsv aside too"   '[[ -f .sparring/previous/reviews.tsv && ! -f .sparring/reviews.tsv ]]'
check "init leaves no stale rounds"        '! compgen -G ".sparring/round-*" >/dev/null && [[ ! -f .sparring/task.md ]]'

echo "challenge"
out="$("$REVIEW" challenge init codex,agy+run </dev/null 2>&1)"; code=$?
check "init starts a challenge"            '[[ $code -eq 0 && -f .sparring/challenge/reviews.tsv && "$out" == *"READY_REVIEWERS: codex agy"* ]]'
"$REVIEW" challenge ask 1 codex </dev/null >/dev/null 2>&1; code=$?
check "ask needs a brief"                  '[[ $code -eq 2 ]]'
echo "Why does x stay 1?" > .sparring/challenge/brief.md
out="$("$REVIEW" challenge ask 1 codex </dev/null 2>&1)"; code=$?
check "ask 1 needs the conclusion first"   '[[ $code -eq 2 && "$out" == *"conclusion.md is missing"* ]]'
echo "x is never reassigned." > .sparring/challenge/conclusion.md
rm -f "$FAKE_ARGS.sawconclusion"
echo "y = 3" >> a.py   # uncommitted: the +run copy must have it
out="$(FAKE_AGY_ARGS="$T/agyargs" "$REVIEW" challenge ask 1 codex/default agy+run </dev/null 2>"$T/err")"; code=$?
check "both reviewers answer"              '[[ $code -eq 0 && "$out" == *"== reviewer 1: codex/default:high, ok =="*"\"answer\""*"== reviewer 2: agy+run/default:high, ok =="* ]]'
check "conclusion hidden from reviewers"   '[[ ! -e "$FAKE_ARGS.sawconclusion" && ! -e "$(git rev-parse --absolute-git-dir)/sparring-conclusion.md" ]]'
check "conclusion back, and in the output" '[[ "$(cat .sparring/challenge/conclusion.md)" == "x is never reassigned." && "$out" == "== your conclusion, on file before the reviewers ran"*"x is never reassigned."*"== reviewer 1"* ]]'
check "answers saved by number"            '[[ -s .sparring/challenge/round-1.1.answer.json && -s .sparring/challenge/round-1.2.answer.json ]]'
check "agy answer unwrapped"               '! grep -q structured_output .sparring/challenge/round-1.2.answer.json'
check "challenge schema passed"            'grep -q challenge.schema.json "$FAKE_ARGS" && grep -q challenge.schema.json "$T/agyargs"'
check "prompt: brief and evidence rules"   'grep -q "challenge/brief.md" "$FAKE_ARGS" && grep -q "Every finding needs evidence" "$FAKE_ARGS" && grep -q "give at most 10" "$FAKE_ARGS" && grep -q "\"checked:\"" "$FAKE_ARGS"'
check "effort defaults to high"            'grep -qx model_reasoning_effort=high "$FAKE_ARGS"'
cwd="$(cat "$T/agyargs.cwd")"
check "agy+run: in a copy, removed after"  '[[ "$cwd" == */sparring-copy.*/project && ! -d "$cwd" ]]'
check "agy+run: copy has uncommitted work" '[[ "$(cut -d"|" -f1 "$T/agyargs.copy")" == "y = 3" ]]'
check "agy+run: may run commands"          '! grep -qx plan "$T/agyargs"'
check "recorded per reviewer"              'grep -qP "^1\tchallenge-1\tcodex\tgpt-fake\thigh\t[0-9]+\t1234\t1\tok$" .sparring/challenge/reviews.tsv && grep -qP "^1\tchallenge-2\tagy\+run\tdefault\thigh\t" .sparring/challenge/reviews.tsv'
check "the run's files are left alone"     '[[ ! -f .sparring/reviews.tsv ]]'
FAKE_AGY_OUT='{"answer":"x — y, naïve","findings":[],"unchecked":[]}' FAKE_AGY_ARGS="$T/agyargs2" "$REVIEW" challenge ask --only 2 1 codex agy </dev/null >/dev/null 2>&1
check "agy answer keeps non-ASCII text"    'grep -q "x — y, naïve" .sparring/challenge/round-1.2.answer.json'
"$REVIEW" challenge ask 2 codex agy+run </dev/null >/dev/null 2>&1; code=$?
check "round 2 needs a reply"              '[[ $code -eq 2 ]]'
printf '# My conclusion\nx is never reassigned.\n## Reviewer 1\nC1: agreed\n## Reviewer 2\nC1: agreed\n' > .sparring/challenge/reply.md
out="$(FAKE_AGY_ARGS="$T/agyargs" "$REVIEW" challenge ask 2 codex agy+run:low </dev/null 2>/dev/null)"; code=$?
check "round 2 gives verdicts"             '[[ $code -eq 0 && "$out" == *"reviewer 2: agy+run/default:low, ok"*"\"verdict\""* ]]'
check "round 2 sees its answer and reply"  'grep -q "round-1.1.answer.json" "$FAKE_ARGS" && grep -q "heading Reviewer 2" "$T/agyargs" && grep -q "challenge/reply.md" "$T/agyargs"'
check "reply schema passed"                'grep -q challenge-reply.schema.json "$FAKE_ARGS"'
out="$("$REVIEW" challenge ask 2 codex agy agy </dev/null 2>&1)"; code=$?
check "round 2 skips a reviewer without an answer" '[[ $code -eq 0 && "$out" == *"reviewer 3 (agy) has no round 1 answer"* ]]'
out="$(FAKE_AGY_ARGS="$T/agyargs" "$REVIEW" challenge ask --only 2 1 codex agy </dev/null 2>/dev/null)"; code=$?
check "--only runs just those"             '[[ $code -eq 0 && "$out" == *"reviewer 2: agy"* && "$out" != *"reviewer 1"* ]]'
out="$(FAKE_AGY_ARGS="$T/agyargs" FAKE_ANSWER='{"answer":1}' "$REVIEW" challenge ask 1 codex agy </dev/null 2>&1)"; code=$?
check "one bad answer: the rest still count" '[[ $code -eq 0 && "$out" == *"reviewer 1: codex/default:high, invalid"* && "$out" == *"reviewer 2: agy/default:high, ok"* ]]'
FAKE_ANSWER='{"answer":1}' "$REVIEW" challenge ask 1 codex </dev/null >/dev/null 2>&1; code=$?
check "no valid answer exits 4"            '[[ $code -eq 4 ]]'
start=$SECONDS
FAKE_SLEEP=30 "$REVIEW" challenge ask --timeout 2 1 codex </dev/null >/dev/null 2>&1; code=$?
check "all timed out: exit 7, promptly"    '[[ $code -eq 7 ]] && (( SECONDS - start < 15 ))'
FAKE_TOUCH=a.py "$REVIEW" challenge ask 1 codex </dev/null >/dev/null 2>&1; code=$?
check "a changed tree rejects the answers" '[[ $code -eq 6 ]] && tail -n 1 .sparring/challenge/reviews.tsv | grep -qP "\trejected$"'
"$REVIEW" challenge ask 1 nosuch/x </dev/null >/dev/null 2>&1; code=$?
check "rejects an unknown tool"            '[[ $code -ne 0 ]]'
out="$("$REVIEW" challenge init codex </dev/null 2>&1)"
check "init keeps the last challenge"      '[[ "$out" == *"previous challenge moved"* && -f .sparring/challenge-previous/brief.md && ! -f .sparring/challenge/brief.md ]]'
out="$(FAKE_AGY_PROBE_EXIT=1 FAKE_AGY_PROBE="auth required" "$REVIEW" challenge init </dev/null 2>&1)"; code=$?
check "no tools: a signed-out agy is left out" '[[ $code -eq 0 && "$out" == *"READY_REVIEWERS: codex"* && "$out" != *"READY_REVIEWERS: codex agy"* ]]'

echo "challenge --at (clean copy of a commit)"
head_sha="$(git rev-parse HEAD)"
out="$("$REVIEW" challenge init --at HEAD codex,agy </dev/null 2>&1)"; code=$?
check "--at: commit saved"                 '[[ $code -eq 0 && "$(cat .sparring/challenge/at)" == "$head_sha" && "$out" == *"clean copy of commit ${head_sha:0:12}"* ]]'
"$REVIEW" challenge init --at nosuchrev codex </dev/null >/dev/null 2>&1; code=$?
check "--at: a bad commit is refused"      '[[ $code -eq 2 ]]'
"$REVIEW" challenge init --at HEAD codex,agy </dev/null >/dev/null 2>&1
echo "Why does x stay 1?" > .sparring/challenge/brief.md
echo "x is never reassigned." > .sparring/challenge/conclusion.md
echo "a dirty line" >> a.py   # an uncommitted change the reviewers must not see
rm -f "$FAKE_ARGS.ccwd" "$T/agyargs.cwd"
out="$(FAKE_AGY_ARGS="$T/agyargs" "$REVIEW" challenge ask 1 codex agy </dev/null 2>"$T/err")"; code=$?
ccwd="$(cat "$FAKE_ARGS.ccwd" 2>/dev/null)" acwd="$(cat "$T/agyargs.cwd" 2>/dev/null)"
check "--at: both answered"                '[[ $code -eq 0 && "$out" == *"reviewer 1: codex/default:high, ok"* && "$out" == *"reviewer 2: agy/default:high, ok"* ]]'
check "--at: codex ran in a copy too"      '[[ "$ccwd" == */sparring-copy.*/project && "$acwd" == */sparring-copy.*/project && "$ccwd" != "$acwd" ]]'
check "--at: copy is the commit alone"     '[[ "$(cat "$FAKE_ARGS.ccopy")" == "$(git show HEAD:a.py | tail -n 1)|challenge |0" ]]'
check "--at: plain agy still in plan mode" 'grep -qx plan "$T/agyargs"'
check "--at: prompt names the commit"      'grep -q "at commit $head_sha, with no uncommitted changes" .sparring/challenge/round-1.1.prompt.txt'
check "--at: copies removed afterwards"    '[[ -n "$ccwd" && ! -d "$(dirname "$ccwd")" && ! -d "$(dirname "$acwd")" ]]'
mkdir -p "$T/agyhome/brain/fake-conv-1/.system_generated/logs"
printf '{"model":"gemini-fake-low"}\n{"model":"gemini-fake-high"}\n' > "$T/agyhome/brain/fake-conv-1/.system_generated/logs/transcript_full.jsonl"
SPARRING_AGY_HOME="$T/agyhome" FAKE_AGY_ARGS="$T/agyargs" "$REVIEW" challenge ask --only 2 1 codex agy </dev/null >/dev/null 2>&1
check "agy: model read from its transcript" 'tail -n 1 .sparring/challenge/reviews.tsv | grep -qP "^1\tchallenge-2\tagy\tgemini-fake-high\thigh\t"'
git config core.autocrlf true   # a.py is dirty with LF endings: plain git would warn about CRLF
out="$("$REVIEW" challenge ask --only 1 1 codex agy </dev/null 2>&1)"; code=$?
check "no CRLF warnings in the output"     '[[ $code -eq 0 && "$out" != *"LF will be replaced"* ]]'
git config --unset core.autocrlf
git checkout -q -- a.py

echo "status"
# Round files are written by hand here; status only reads them.
ST=.st
rv() {  # rv <file> [blocking ids...]
  local f="$1" items="" id v=changes_requested; shift
  for id in "$@"; do items="${items:+$items,}{\"id\":\"$id\",\"severity\":\"blocking\",\"location\":\"a\",\"comment\":\"c\",\"suggestion\":\"\"}"; done
  [[ -z "$items" ]] && v=approve
  echo "{\"verdict\":\"$v\",\"summary\":\"s\",\"issues\":[$items],\"withdrawn\":[]}" > "$ST/$f"
}
st() { SPARRING_DIR=$ST "$REVIEW" status </dev/null 2>&1; }
field() { st | sed -n "s/^$1: //p"; }
SPARRING_DIR=$ST "$REVIEW" init codex --rounds 2 --tiebreaker </dev/null >/dev/null 2>&1
check "init saves rounds and tiebreaker"   'grep -qx rounds=2 $ST/config && grep -qx tiebreaker=1 $ST/config'
check "fresh run: review 1"                '[[ "$(field next)" == "review 1" ]]'
rv round-1.review.json R1 R2
check "after review: respond"              '[[ "$(field next)" == "respond 1" ]]'
printf 'R1: FIXED - x\n- **R2**: REBUTTED - y\n' > $ST/round-1.response.md
check "after response: next review"        '[[ "$(field next)" == "review 2" && "$(field response_file)" == "$ST/round-1.response.md" && "$(field tier)" == same ]]'
rv round-2.review.json R2
echo 'R2: REBUTTED - still' > $ST/round-2.response.md
check "round limit: escalation on deep"    '[[ "$(field next)" == "review 3" && "$(field tier)" == deep && "$(field stage)" == escalation ]]'
check "kept rebuttal is disputed"          '[[ "$(field disputed)" == R2 ]]'
rv round-3.review.json R2 R3
check "escalation: respond"                '[[ "$(field next)" == "respond 3" ]]'
printf 'R2: REBUTTED\nR3: rebutted, no\n' > $ST/round-3.response.md
check "rebuttal left: tiebreak"            '[[ "$(field next)" == "tiebreak 3" ]]'
rv round-3.tiebreak.review.json R3
check "tiebreak kept: fix it"              '[[ "$(field next)" == "fix-after-tiebreak 3" && "$(field fix)" == R3 && "$(field closed)" == R2 ]]'
echo 'R3: FIXED after tiebreak, z' >> $ST/round-3.response.md
check "fixed after tiebreak: final review" '[[ "$(field next)" == "review 4" && "$(field stage)" == final ]]'
rv round-4.review.json R2
check "closed issue raised again ignored"  '[[ "$(field next)" == finish && "$(field result)" == approved-after-tiebreak ]]'
rv round-4.review.json R5
check "still open: ask the user"           '[[ "$(field next)" == ask-user && "$(field open)" == R5 ]]'
echo 'R5: user chose the reviewer fix' > $ST/round-4.response.md
check "decisions recorded: last review"    '[[ "$(field next)" == "review 5" ]]'
rv round-5.review.json R5
check "after last review: finish"          '[[ "$(field next)" == finish && "$(field result)" == user-decided ]]'

SPARRING_DIR=$ST "$REVIEW" init codex </dev/null >/dev/null 2>&1
check "default limit is 3, no tiebreaker"  '[[ "$(field limit)" == 3 ]] && grep -qx tiebreaker=0 $ST/config'
rv round-1.review.json R1; echo 'R1: FIXED' > $ST/round-1.response.md
rv round-2.review.json R1; echo 'R1: FIXED, again' > $ST/round-2.response.md
check "no progress: tier up"               '[[ "$(field next)" == "review 3" && "$(field tier)" == up ]]'
SPARRING_DIR=$ST "$REVIEW" init codex </dev/null >/dev/null 2>&1
rv round-1.review.json R1; echo 'R1: REBUTTED - wrong' > $ST/round-1.response.md
rv round-2.review.json R4
check "new id is a new issue"              '[[ "$(field next)" == "respond 2" && "$(field disputed)" == "" ]]'
printf 'R4: SAME AS R1\nR4: REBUTTED - see round 1\n' > $ST/round-2.response.md
check "SAME AS links ids"                  '[[ "$(field open)" == R1 && "$(field disputed)" == R1 ]]'
check "all disputed: early deadlock"       '[[ "$(field next)" == "review 3" && "$(field stage)" == escalation && "$(field note)" == *"before the round limit"* ]]'
rv round-3.review.json R1; echo 'R1: REBUTTED' > $ST/round-3.response.md
check "no tiebreaker: final review"        '[[ "$(field next)" == "review 4" ]]'
SPARRING_DIR=$ST "$REVIEW" init codex </dev/null >/dev/null 2>&1
rv round-1.review.json
check "approve: finish"                    '[[ "$(field next)" == finish && "$(field result)" == approved ]]'
rm -rf $ST

echo "launcher"
mkdir -p "$T/bin2"; printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@"\n' > "$T/bin2/claude"; chmod +x "$T/bin2/claude"
out="$(PATH="$T/bin2:$PATH" "$ROOT/bin/sparring" --orchestrator fable --dev sonnet,opus --tiebreaker agy/default:high --rounds 4 add rate limiting)"
expected=$'--model\nfable\n/sparring:run orchestrator=fable dev=sonnet,opus tiebreaker=agy/default:high rounds=4 add rate limiting'
check "passes --model and options"         '[[ "$out" == "$expected" ]]'

echo
echo "$pass passed, $fail failed"
((fail == 0))
