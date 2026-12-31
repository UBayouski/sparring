#!/usr/bin/env bash
# Reviewer adapter: Google Antigravity CLI (agy). Beta.
# Contract: <adapter> <model|default> <effort> <schema-file> <out-file> <prompt-file>
#
# agy has no read-only sandbox like Codex, so this runs in plan mode (read-only) with the terminal
# sandbox on, and the driver rejects the review if any file changed. With
# SPARRING_ALLOW_COMMANDS=1 (reviewer agy+run) the driver has started it inside a disposable
# copy of the project, so it runs in agy's default mode and may run tests there.
set -euo pipefail

# --meta <log-file>: print what this adapter logged about the run (see codex.sh). agy's
# envelope reports tokens but not the model; the model is read from agy's own log of the
# conversation (brain/<conversation_id>/), when that file exists.
if [[ "${1:-}" == --meta ]]; then
  sed -n 's/^sparring-meta: //p' "$2" | tr -d '\r'
  exit 0
fi

model="$1" effort="$2" schema="$3" out="$4" prompt_file="$5"

# The Windows agy installer only updates PATH for new terminals; find a fresh install anyway.
if ! command -v agy >/dev/null 2>&1 && [[ -n "${LOCALAPPDATA:-}" ]]; then
  agy_bin="$(cygpath -u "$LOCALAPPDATA" 2>/dev/null || echo "$LOCALAPPDATA")/agy/bin"
  [[ -x "$agy_bin/agy.exe" ]] && export PATH="$agy_bin:$PATH"
fi
command -v agy >/dev/null 2>&1 || { echo "agy CLI not found; run /sparring:check" >&2; exit 127; }

# agy efforts: low, medium, high, xhigh, max (model dependent). Map "minimal" to low.
[[ "$effort" == minimal ]] && effort=low

# Plan mode keeps agy read-only, but in agy 1.5 it also denies every shell command (allow
# rules are ignored there), and a denied command ends the turn with no verdict. So agy is
# told up front to work from the files only. If it asks for a command anyway, it gets one
# retry with a stricter note. Outside plan mode agy can write files, so that is not an option.
# Headless plan mode also denies reading any file outside the project folder (an SDK, system
# headers) or inside its .git folder (git history), and that denial ends the turn the same
# way: same note up front, same one retry.
NO_COMMANDS='Important for this reviewer: shell commands are not available here, so ignore the earlier permission to run tests or linters. Asking for any command ends the review with no result. You can read only files inside this project folder, and not its .git folder: reading any other file (an SDK, system headers, another project, git history) is denied and also ends the review with no result. Use only your file reading tools, and say in summary what you could not verify without running code or reading outside the project.'
RETRY_NOTE='Your previous attempt asked for a shell command and was stopped. Do not request any command or tool that runs code. Read the files and return the verdict.'
RETRY_READ_NOTE='Your previous attempt tried to read a file outside this project folder or inside its .git folder and was stopped. Read only project files outside .git, and list what you could not check as unverified. Return the verdict.'

# Stop agy a little before the driver's watchdog does, so it can exit cleanly.
limit="${SPARRING_REVIEW_TIMEOUT:-540}"
((limit > 60)) && limit=$((limit - 15))
started=$SECONDS

allow_commands=0; [[ "${SPARRING_ALLOW_COMMANDS:-0}" == 1 ]] && allow_commands=1

run_agy() {  # <prompt> <timeout-seconds>
  local a=(-p "$1" --output-format json --json-schema "$schema"
           --sandbox --effort "$effort" --print-timeout "${SPARRING_AGY_TIMEOUT:-${2}s}")
  ((allow_commands)) || a+=(--mode plan)
  [[ "$model" != default ]] && a+=(--model "$model")
  agy "${a[@]}" </dev/null
}
tokens_of() { grep -o '"total_tokens": *[0-9]*' <<< "$1" | head -n 1 | grep -o '[0-9]*$' || true; }
# The model that answered, from agy's transcript of the conversation (an internal file: if it
# moves in a later agy version, nothing is printed and the driver records the requested model).
model_of() {
  local id f
  id="$(grep -o '"conversation_id": *"[A-Za-z0-9-]*"' <<< "$1" | head -n 1 | sed 's/.*"\([A-Za-z0-9-]*\)"$/\1/')" || true
  [[ -n "$id" ]] || return 0
  f="${SPARRING_AGY_HOME:-$HOME/.gemini/antigravity-cli}/brain/$id/.system_generated/logs/transcript_full.jsonl"
  [[ -f "$f" ]] || return 0
  grep -o '"model": *"[A-Za-z0-9._:/-]*"' "$f" | tail -n 1 | sed 's/.*"\([^"]*\)"$/\1/' || true
}

prompt="$(cat "$prompt_file")"
((allow_commands)) || prompt+=$'\n\n'"$NO_COMMANDS"
# agy's model ids carry the effort (gemini-4-neon-high), and it refuses a short name such as
# "neon" at once. If the refused name is no listed id, but exactly one listed id contains it
# and ends in the effort, run with that id; otherwise print the ids that contain it.
resolve_model() {
  local ids match pick
  [[ "$model" != default ]] && ((SECONDS - started < 30)) || return 1
  ids="$(agy models 2>/dev/null </dev/null | tr -d '\r' | awk '{print $1}')" || return 1
  grep -qxF -- "$model" <<< "$ids" && return 1   # a real id: the failure is something else
  match="$(grep -F -- "$model" <<< "$ids" || true)"
  [[ -n "$match" ]] || { echo "sparring: agy lists no model with \"$model\" in its id (run: agy models)" >&2; return 1; }
  pick="$(grep -- "-$effort\$" <<< "$match" || true)"
  if [[ -n "$pick" && "$(grep -c . <<< "$pick")" -eq 1 ]]; then
    echo "sparring: agy has no model id \"$model\"; running $pick, the only id with that name at effort $effort" >&2
    model="$pick"; return 0
  fi
  echo "sparring: agy has no model id \"$model\". Ids with that name: $(tr '\n' ' ' <<< "$match"). Put one of them in the reviewer entry." >&2
  return 1
}
envelope="$(run_agy "$prompt" "$limit")" && rc=0 || rc=$?
if ((rc != 0)); then
  resolve_model || exit "$rc"
  envelope="$(run_agy "$prompt" "$limit")"
fi
[[ -n "$envelope" ]] || { echo "agy returned no output (older agy versions drop output when not run in a terminal; update agy)" >&2; exit 4; }
attempts=1 total="$(tokens_of "$envelope")"

# The file (outside the project, or in .git) that agy was denied, from its transcript (empty
# if none found). The transcript is JSON, so Windows backslashes appear doubled.
denied_read_of() {
  local id f
  id="$(grep -o '"conversation_id": *"[A-Za-z0-9-]*"' <<< "$1" | head -n 1 | sed 's/.*"\([A-Za-z0-9-]*\)"$/\1/')" || true
  [[ -n "$id" ]] || return 0
  f="${SPARRING_AGY_HOME:-$HOME/.gemini/antigravity-cli}/brain/$id/.system_generated/logs/transcript_full.jsonl"
  [[ -f "$f" ]] || return 0
  grep -o 'user denied permission for read_file([^)]*' "$f" | head -n 1 | sed 's/.*read_file(//; s/\\\\/\\/g' || true
}

left=$((limit - (SECONDS - started)))
denied_read=""
if ((!allow_commands)) && ! grep -q '"structured_output"' <<< "$envelope"; then
  if grep -q '"denied_actions":.*"command"' <<< "$envelope"; then note="$RETRY_NOTE"
    msg="agy asked for a shell command, which plan mode denies; retrying once without commands"
  elif grep -q '"denied_actions":.*"read_file"' <<< "$envelope"; then note="$RETRY_READ_NOTE"
    denied_read="$(denied_read_of "$envelope")"
    msg="agy was denied reading ${denied_read:-a file} (outside the project, or in .git), which plan mode denies; retrying once with project files only"
  else note=""
  fi
  if [[ -n "$note" ]] && ((left >= 60)); then
    echo "$msg" >&2
    envelope="$(run_agy "$prompt"$'\n\n'"$note" "$left")" || true
    attempts=2
    t="$(tokens_of "$envelope")"; [[ -n "$t" ]] && total=$(( ${total:-0} + t ))
  fi
fi
[[ -n "$total" ]] && echo "sparring-meta: tokens=$total" >&2
ran="$(model_of "$envelope")"; [[ -n "$ran" ]] && echo "sparring-meta: model=$ran" >&2
echo "sparring-meta: attempts=$attempts" >&2

# The verdict is in the envelope's structured_output field. Use whichever JSON tool exists.
extract() {
  if command -v jq >/dev/null 2>&1; then
    jq -e '.structured_output // empty'
  elif python3 -c '' >/dev/null 2>&1; then   # probe: Windows may have a python3 stub
    # Bytes in and out as UTF-8: on Windows Python's default is the ANSI code page (cp1252),
    # which turned every dash in a review into mojibake.
    python3 -c 'import json,sys; d=json.loads(sys.stdin.buffer.read().decode("utf-8")); s=d.get("structured_output"); sys.exit(1) if s is None else sys.stdout.buffer.write((json.dumps(s, indent=2, ensure_ascii=False) + "\n").encode("utf-8"))'
  elif command -v node >/dev/null 2>&1; then
    node -e 'let t="";process.stdin.setEncoding("utf8");process.stdin.on("data",c=>t+=c).on("end",()=>{const s=JSON.parse(t).structured_output;if(s==null)process.exit(1);console.log(JSON.stringify(s,null,2))})'
  else
    cat   # no JSON tool: keep the whole envelope; the orchestrator reads structured_output itself
  fi
}
if [[ -z "$envelope" ]] || ! printf '%s' "$envelope" | extract > "$out"; then
  echo "agy envelope has no structured_output:" >&2
  printf '%s\n' "$envelope" >&2
  # agy's own message suggests an allow-rule in settings.json; that is not the fix here.
  if grep -q '"denied_actions":.*"read_file"' <<< "$envelope"; then
    p="$(denied_read_of "$envelope")"; p="${p:-$denied_read}"
    echo "sparring: agy can read only project files outside .git${p:+ (it asked for $p)}. Copy what the reviewers need (for git history, the git log output) into the run folder under .sparring/ and name it in the brief, then run this reviewer again." >&2
  fi
  exit 4
fi
