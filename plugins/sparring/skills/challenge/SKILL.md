---
name: challenge
description: Sparring, review only. Have other vendors' CLIs (Codex, Antigravity in beta) check a question, diagnosis, analysis or decision independently, from the evidence alone, and report where they agree with Claude and where they don't. Changes no code.
argument-hint: "[reviewer=tool/model:effort,...] [rounds=1|2] [at=<commit>] <question or claim to check>"
disable-model-invocation: true
allowed-tools: Bash("${CLAUDE_SKILL_DIR}/../run/scripts/review.sh" challenge *) Bash(${CLAUDE_SKILL_DIR}/../run/scripts/review.sh challenge *) PowerShell(powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_SKILL_DIR}/../run/scripts/review.ps1" challenge *) PowerShell(pwsh -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_SKILL_DIR}/../run/scripts/review.ps1" challenge *) Bash(git status *) Bash(git diff *) Bash(git log *) Bash(git show *) Read Write Grep Glob
---

# Sparring challenge: independent reviewers check one question

Arguments: $ARGUMENTS

You are the **orchestrator**. Nobody writes code here. You prepare a brief with the evidence,
reviewer CLIs from other vendors answer it independently, and you report where they agree with
your own conclusion and where they don't. Work without asking the user, except for setup
problems.

**Do not change project files.** You write only inside `.sparring/challenge/`.

## 0. Parse the arguments

Read leading `key=value` options; everything else is the question.

| Option | Meaning | Default |
|---|---|---|
| `reviewer=` | Reviewers, comma-separated. Each entry is `tool/model:effort`; `tool/` defaults to `codex/`, model `default` means the tool's own default, `:effort` defaults to `high`. A bare tool name works too: `agy`, `agy+run:medium` | one entry per ready tool: `codex/default:high,agy/default:high` |
| `rounds=` | `2` allows one follow-up round in which the reviewers see your conclusion and reply; `1` stops after the first answers | `2` |
| `at=` | A commit: every reviewer works in a clean disposable copy of it, without uncommitted changes, run notes or later commits. Set it yourself, even when the user did not, when the question is about a past commit, or when the working tree holds changes or notes that could lead the reviewers | none: reviewers read the live project (`agy+run` gets a copy with uncommitted changes) |

Reviewer tools: `codex` (OpenAI Codex CLI, runs read-only commands in its own sandbox), `agy`
(Google Antigravity CLI, beta: reads files only) and `agy+run` (agy in a disposable copy of
the project, where it may run tests). Two reviewers from different vendors are worth more
than one: their findings and verdicts often differ.

## 1. Pick the script for this platform

Your environment info gives the platform.
- **macOS, Linux, WSL**, or **Windows with the Bash tool** (Git Bash): run
  `"${CLAUDE_SKILL_DIR}/../run/scripts/review.sh" challenge <args>`. Keep the double quotes.
- **Windows without the Bash tool**: run
  `powershell -NoProfile -ExecutionPolicy Bypass -File "${CLAUDE_SKILL_DIR}/../run/scripts/review.ps1" challenge <args>`
  (`pwsh` in place of `powershell` if it is installed).

Below, `CHALLENGE <args>` means that command.

**Timeouts.** All reviewers run at once and can take several minutes. Run every
`CHALLENGE ask ...` call with the tool's `timeout` set to `600000`. The script stops them
after 540 seconds. If a reviewer timed out (its line says `timeout`), run it alone once more
with `--timeout 1800 --only <its number>` added right after `ask`, the same reviewer list,
and `run_in_background: true`; wait for the completion notification and read its output.

## 2. Set up

1. Run `CHALLENGE init [--at <commit>] <tools>` (`--at` from `at=`), where `<tools>` is the comma-separated set of tools in
   `reviewer=` (for example `codex,agy`). Without `reviewer=`, run `CHALLENGE init` with no
   tools, and use one `<tool>/default:high` entry for each tool on its `READY_REVIEWERS:`
   line. If only one is ready, use it, and say in the report that only one reviewer was
   available. When answering needs something run (tests at a commit, a reproduction), use
   `agy+run` in place of `agy`; if the user's `reviewer=` has plain `agy` for such a question,
   keep it, and say in the report that `agy+run` could have run it.
   - If it reports missing prerequisites, run the `sparring:check` skill to fix them, then
     run `CHALLENGE init` again. Stop if they are still missing.
   - If it reports no git repository, or no commits: the script needs a commit to copy the
     project from and to notice changed files. In a folder that holds only the material
     under review (research notes, a hackathon folder), make one yourself: `git init` if
     needed, then commit only the files or the folder the reviewers should read, never
     the whole tree (`git add -A`). Leave your own ranking or draft answer out of that commit and pass it as
     `--at`, so the reviewers do not see those files. Say in the report that you created
     the repository or the commit, and that deleting `.git` undoes it. In any other folder
     (source code without git, a folder inside a larger tree), tell the user and stop.
   - With `--at`, the reviewers see only that commit and `.sparring/challenge/`. Put every
     file they need from elsewhere (logs, later versions, notes) in `.sparring/challenge/`.
   - `.sparring/` holds a `.gitignore` with `*`, so git already ignores it. Do not add it to
     `.gitignore` or `.git/info/exclude`.
2. Gather the evidence yourself first: read the code, run read-only commands, collect logs.

## 3. Write the brief, without your conclusion

Write `.sparring/challenge/brief.md`. The reviewers start with nothing but this file and the
project, so make it complete and neutral. Write it, `conclusion.md` and later `reply.md` with
the Write tool, each as its own step, and run `CHALLENGE ask` as a command of its own: a
shell command that writes the files and starts the reviewers in one go hides the brief and
your conclusion from the user.

- **The question**, phrased openly ("What causes X?", "Is this migration safe to run twice?"),
  not as the answer you expect. If the user asked to test a specific claim, state it as a
  claim to test; the reviewers are told to try to refute it.
- **The evidence**: file paths with line ranges, commands with their output, error messages,
  log excerpts. Save long outputs as extra files in `.sparring/challenge/` and name them.
  The reviewers cannot fetch anything: Codex can run web searches but no network commands
  (`curl`, `gh`), and `agy` has neither. Save anything fetched online (CI logs, pull request
  or issue data, `gh` output) as files there too, and say where each one came from.
  The same goes for online documentation the answer depends on (an API reference, a rules
  page): attach the pages. Left as an open point in the brief, only Codex can look them up,
  so those facts get one reviewer, not two.
- **Files, not folders.** Name each file a reviewer should read. Plain `agy` cannot list a
  folder, so "the earlier review is in `.sparring/challenge-previous/`" leaves it guessing
  file names.
- **Files outside the project, and git history.** Plain `agy` can read only project files
  outside `.git`: a read of an SDK, system headers, another repository or `.git/` is denied
  and costs it a retry or its whole review. When the answer may depend on such files (does
  the SDK ship these headers, what does this system config say, when did this change), check
  them yourself and save what you found (a listing, the relevant lines with their paths,
  `git log` output) as a file in `.sparring/challenge/`.
- **Only current evidence.** Before attaching a file, check it still matches the project:
  notes, checklists and requirement files go stale. Leave out what is out of date, or say in
  the brief which parts no longer hold. Reviewers treat every attached file as true.
- **The code the evidence depends on**: helper functions, callers, config, the tests that
  cover it. A brief that leaves them out costs the reviewers a round of guessing.
- **Scope**: what is out of scope, and what you already ruled out, with how.
- **No conclusion.** Leave out your own answer, your hypothesis and any wording that leans
  toward it. Showing a reviewer your conclusion makes it likely to agree.

Then write your own conclusion to `.sparring/challenge/conclusion.md`, in two or three
lines: your answer, and every score or number you will later call yours. `ask 1` refuses to
run without it. The reviewers cannot read it: the script moves it out of the project while
they run and puts it back afterwards. Keep it out of every other file. Do not change it
after round 1 has run: a changed conclusion goes in `reply.md` and in the report.

## 4. Round 1

The output of `ask 1` starts with your conclusion as it was on file before the reviewers
ran. In the report, "before the reviewers" means that text and nothing else: quote it, and
do not add a score or a point it does not hold. If you also tell the user your conclusion
before the call, write it as reply text; the user may see only a summary of your thinking.

Run `CHALLENGE ask 1 <entry> <entry> ...`, one argument per reviewer entry. Every reviewer
runs at once. The output has one `== reviewer N: tool/model:effort, result ==` line per
reviewer, each followed by its answer when the result is `ok`:

```
answer       its own answer to the question
confidence   high | medium | low
findings     [{id, location, claim, evidence}]
unchecked    what it could not verify
```

**Read every answer in full.** Run `CHALLENGE ask` as written: do not pipe it through `tail`
or `head`, which cuts the start (your conclusion, the result lines, the first reviewer's
answer). Two long answers can still exceed what the tool shows you. Each answer is saved as
`.sparring/challenge/round-<round>.<N>.answer.json`: if the output is cut or shortened, read
those files, with every finding and `unchecked`, before you compare.

**Results and exit codes.** Exit 0 means at least one answer is valid; others may say
`failed`, `invalid` or `timeout`. For `failed` or `invalid`, read the end of that reviewer's
log first and find the cause. If the brief can remove it (a file outside the project it was
denied: attach what it needed), do that, then run that one reviewer again once with
`--only N`. A retry with nothing changed usually fails the same way. In the report, give the
cause the log shows, not a guess. If the CLI refused the model name, the id may be spelled
differently from how the user said it ("astra 6.3" was `gpt-6.3-astra`): compare it with the
id of the tool's default model in `reviews.tsv` and try the matching spelling once before you
fall back to `default`; say in the report which id ran. For `agy` the script does this
itself: its ids carry the effort (`gemini-4-neon-high`), so for a short name ("neon") it runs
the one id with that name at the entry's effort, and otherwise its log lists the ids to
choose from. Keep the entry as you wrote it for round 2. Exit 4 means no answer was valid: run the same command once more, then show
the error and stop. Exit 7 means all of them timed out: see Timeouts. Exit 6 means the
working tree changed while they ran, and every answer was rejected: show the user
`git status` and stop.

## 5. Compare, then round 2 if it helps

For each answer, compare it with your conclusion: agrees, disagrees, or agrees for a
different reason. Check every finding that goes against you yourself, in the code. Do not
dismiss it because the other reviewer agreed with you. When two reviewers contradict each
other on a fact, check it yourself, whichever side you were on. If reading cannot settle a
finding but a run can, and you already have the means (a test, a script you wrote for the
brief), run it before you report. A reviewer's proposed alternative rests on facts too:
check them against the other reviewer's findings before you offer it to the user. Two
reviewers rarely say they contradict each other; one proposal often quietly conflicts with
the other's finding. To settle a contradiction against a reviewer with "the docs have no X",
first read every page that reviewer cited: a claim that something does not exist needs the
whole reference, not the one page you opened.

**Novelty claims** (prior art, "nobody does X", "this differentiates it") need the same
care, because absence is the hardest thing to show:
- "Not found" is not "unclaimed". Report what was searched and how deep, not that a gap
  exists.
- An item known only by its title or a snippet is unknown, not ruled out. If its title
  touches the differentiator, open it before you report; if nobody could, name it in the
  report as the open risk.
- A differentiator a reviewer proposes is a novelty claim too. Search for it once in its
  own words before you put it in the report. Search for what it does and for whom too, not
  only its name: a "waiver register" is also an approval with an expiry, a lease, a hold on
  a payment. Run those words over the lists you already have.
- In the report, give each idea every close rival that you or a reviewer found, entries in
  the same competition first. Where one reviewer calls a rival close and the other says
  there is none, name both.
- Search beyond hackathon galleries: the sponsor's own blog and sample apps, and shipping
  products in the field.

Run round 2 only if `rounds=2` and at least one reviewer disagrees with your conclusion as
it stands now, or raised a finding you think is wrong. Otherwise go to step 6.
- If their findings changed your conclusion to theirs and you dispute none of them, there
  is nothing to argue: skip round 2. Refuting your answer does not confirm theirs: if you
  take over an alternative a reviewer proposed, say in the report whose proposal it is and
  that nobody has reviewed or tested it.
- If you dispute only minor findings, you may skip round 2, but list each one in the report
  as "disputed, not put back to the reviewer", with your evidence. A finding its reviewer
  ranks among the things to fix first, or backs with a run, is not minor: put your dispute
  to that reviewer in round 2, and test your counter-argument against the evidence in the
  brief first.
- If the disagreement comes down to priorities or risk (when to ship, what to accept), not
  to facts, more evidence will not settle it: skip round 2 and put both sides in the report,
  as a decision for the user.
- Reviewers disagreeing with each other is not a reason to skip. In the report, name the
  rule above that let you skip round 2.
- If the reviewers proposed different alternatives, run round 2 and put each reviewer's
  alternative to the other in `reply.md` ("Reviewer 2 proposes X: score it the same way,
  and say what breaks it"). Otherwise each alternative is judged only by its author, and
  self-scores from two reviewers are not on one scale: do not rank alternatives by them.

Write `.sparring/challenge/reply.md`:

```
# Conclusion
Your conclusion now: the original one, or how a finding changed it.

## Reviewer 1
C1: accepted - what it changes
C2: disputed - why, with the evidence (file and line, command output)

## Reviewer 2
...
```

Before you send it, read the reply once against itself: a conclusion that says one thing in
one line and the opposite in another ("the default view includes X", then "do not change the
default view") costs the round, because the reviewer answers the contradiction.

Then run `CHALLENGE ask 2 <same entries, same order>`. Each reviewer sees its own round 1
answer and the reply, and returns `verdict` (agree | disagree | partly), `comment`, and
`points` with each finding marked `stands` or `withdrawn`. Reviewers without a round 1
answer are skipped. There is no round 3.

## 6. Report

Report briefly:
- The question, and your conclusion (the one in `conclusion.md` before round 1, quoted, and
  the final one if it changed).
- **Verdict**: all reviewers agree, they split, or they disagree with you. For each reviewer:
  tool/model, its answer in one line, its confidence, and (after round 2) its verdict. For
  a `partly` or `disagree`, say what the reviewer still objects to, also when the objection
  is to your reply itself (a contradiction in it, a decision it left open). If
  one reviewer ran things and another only read (plain `agy` cannot run or fetch), say so:
  the same "high" does not weigh the same.
- **The strongest point against your conclusion**, with its evidence, and whether it stands.
  If there is none, say so.
- **The findings, sorted by what you did with them**, most important first in each group:
  - *Confirmed*: you checked it yourself, in the code (file and line) or in the source it
    cites (URL). A source only a reviewer opened goes under *Plausible*, with whose source
    it is. A plain `agy` "checked:" citing a web page is from memory: `agy` cannot fetch.
    A web search result is a summary of pages, not the page: a fact you saw only there goes
    under *Plausible* as "a search result says", until you open the page it names.
    A probe or test a reviewer ran is that reviewer's evidence: name the reviewer ("Codex's
    probe showed"). A finding the reviewer marked "inferred:" stays inferred, however
    plainly the report words it, until you open its source. Code you wrote or read earlier
    in the session counts only if you read the lines the finding names after the reviewers
    answered. Never put "I checked each one" over a group: mark each item as checked by you,
    shown by a reviewer's run, or read by a reviewer.
  - *Plausible, not tested*: it holds up on reading, but needs a run, a live system or a
    second user to settle.
  - *Disputed*: why, with the evidence, and whether the reviewer kept it in round 2 (or that
    it was not put back to the reviewer).
  Say which findings changed your mind. You may leave out minor ones, but then give their
  count and where they are ("5 smaller points, in reviewer 2's answer"), so none is dropped
  without a trace. When reviewers correct a claim in opposite directions (one says its impact
  is overstated, the other understated), give both, not one "narrowed".
  Where one reviewer's finding contradicts another's, name both: "Antigravity says X; Codex
  says the opposite (C10), and the docs it cites back Codex", not "Codex makes the same point".
  When two proposed fixes change the same check, say how they combine (one makes a match
  stricter, the other looser: which cases each one still reaches). If you merge two
  reviewers' fixes into one, the merge is your proposal: say so, and that neither reviewer
  saw it. If one reviewer said to keep what the other said to replace, give both before the
  merge.
  When a reviewer withdraws a point or a ranking in round 2 but rebuts the argument you gave
  against it, report the rebuttal as well as the withdrawal: "Codex dropped it to second
  place, but says an ordinary I/O error triggers it, not only a crash".
- **The option you recommend**: list what the reviewers said would break it, including the
  reviewer that proposed it, and the change that avoids each break. An option that wins the
  comparison still carries its weaknesses into the plan.
- **Outside the question**: what a reviewer found on the way that does not change the answer
  but matters to the project, such as a defect in existing code or a document that is out of
  date. One line each, with its location and whether you checked it. Out of scope for the
  question is no reason to drop it. If there is none, leave the section out.
- What nobody could verify (`unchecked`). Where a quick check would settle a point (one
  command, one click in a browser), say which.
- From `.sparring/challenge/reviews.tsv`: each reviewer call with the model that ran,
  seconds, tokens and result, plus the total time and tokens. If the question turned out to
  be settled by the evidence alone (one log line, one failing assertion), say that one
  reviewer at `medium` would have been enough next time.
- Where the files are: `.sparring/challenge/` (the challenge before this one is in
  `.sparring/challenge-previous/`).

Before you send the report, go through each reviewer's finding ids and the smaller points
in its answer: each one is in the report, in a count, or named as disputed. One finding
can hold several points (a second claim after "Also", a second fix in its evidence, a caveat
on its own fix): reporting the first does not cover the rest. A reduced
version of an option a reviewer rejected as too big ("one scenario fits in 40–55 h") is an
option: list it beside the alternatives. Before you advise against an option because of a
flaw, check whether a reviewer's version of it avoids that flaw (keeps the finding and
labels it, rather than deleting it). If one does, the flaw rules out only the plain
version: report the reviewer's version and score it. Points a reviewer adds or repeats in
a round 2 comment, and the costs it names for an option (a step that runs only on the
live platform, say), count as smaller points too.

Do not change code, and do not start the `run` skill. If the outcome calls for a change,
say what you would change and let the user decide.
