#!/usr/bin/env bash
# Carja enforcement hooks — shared helpers (ADR-0001 D1).
# Sourced by pre-commit / pre-push. Pure POSIX-ish bash; needs git + node (>=20).

# Repo root (empty if not in a git work tree).
carja_repo_root() {
  git rev-parse --show-toplevel 2>/dev/null || true
}

# True (0) for test files. Covers *.test.*, *.spec.*, test_*.*, and tests/ dirs.
carja_is_test_file() {
  printf '%s\n' "$1" | grep -Eiq '(\.|_)(test|spec)\.|(^|/)(tests?|__tests__|specs?)/|(^|/)test_[^/]*$'
}

# True (0) for implementation source files (and NOT test files). Nothing under
# carja/ is: it holds project state, and a one-off script archived there is
# a record, not product code.
carja_is_impl_file() {
  carja_is_test_file "$1" && return 1
  case "$1" in carja/*) return 1 ;; esac
  printf '%s\n' "$1" | grep -Eiq '\.(js|jsx|ts|tsx|mjs|cjs|py|go|rs|java|rb|php|c|h|cc|cpp|hpp|cs|swift|kt|kts|scala|ex|exs|dart|m|mm|vue|svelte)$'
}

# True (0) for eval files (Eval-Driven Law). Mirrors the test-file convention:
# a *.eval.* / *.evals.* infix, or an evals/ (eval/) directory.
carja_is_eval_file() {
  printf '%s\n' "$1" | grep -Eiq '(\.|_)(eval|evals)\.|(^|/)evals?/'
}

# True (0) if the file's CONTENT calls an LLM provider — the non-deterministic
# surface that needs an eval, not just a test. Content-based (LLM calls live in
# ordinary app files), skipping test/eval files themselves. Full provider list,
# accepting occasional false positives (mitigated by the CARJA_NO_EVAL
# waiver) — a missed eval surface is the costlier error.
carja_is_llm_feature_file() {
  local f="$1"
  [ -f "$f" ] || return 1
  carja_is_eval_file "$f" && return 1
  # Only real SOURCE files can be an LLM feature. This excludes shell scripts,
  # docs, and config that merely *mention* a provider name — including the
  # framework's own hooks/skills — and is more correct (an eval covers code that
  # CALLS a provider). carja_is_impl_file already excludes test files.
  carja_is_impl_file "$f" || return 1
  # Whole words only: "coherent" is not `cohere` (field 2026-12, website).
  grep -Eiq '(^|[^[:alnum:]_])(openai|@anthropic-ai|anthropic|langchain|langgraph|llama[-_]?index|google\.generativeai|@google/(genai|generative-ai)|generativeai|vertexai|bedrock-runtime|mistralai|cohere|ollama|huggingface|replicate|litellm)($|[^[:alpha:]])' "$f"
}

# True (0) if every staged line changed in the file (added or removed) is blank
# or a comment line (#, //, /*, *, --). Such a change cannot change what an LLM
# feature does, so it needs no eval. A docstring is not recognised: it counts
# as code, the safe side. $1 = repo root, $2 = path relative to it.
carja_staged_change_is_comment_only() {
  local root="$1" f="$2" lines
  lines="$(git -C "$root" diff --cached -U0 --no-color -- "$f" 2>/dev/null | grep -E '^[+-]' | grep -Ev '^(\+\+\+|---)( |$)')"
  [ -n "$lines" ] || return 1
  printf '%s\n' "$lines" | sed -E 's/^[+-][[:space:]]*//' | grep -Ev '^$|^(#|//|/\*|\*|--)' | grep -q . && return 1
  return 0
}

# True (0) if the path is a brief document — the artifact that records the
# shared understanding reached at convergence, and the first place work starts.
# Quick-Path and Spec-It both converge on `feature-spec.md`.
carja_is_brief_doc() {
  printf '%s\n' "$1" | grep -Eiq '(^|/)feature-spec\.md$'
}

# True (0) if a brief document CONTAINS the brief-check section. Presence, not
# quality — the same call as the Eval-Driven Law's presence gate. A generic hook
# cannot judge whether a challenge is a good one; the Checker does that.
carja_has_brief_check() {
  local f="$1"
  [ -f "$f" ] || return 1
  grep -Eiq '^#{1,6}[[:space:]]*Brief check' "$f"
}

# True (0) if the path is the project's ship-log.
carja_is_ship_log() {
  printf '%s\n' "$1" | grep -Eiq '(^|/)ship-log\.md$'
}

# True (0) if the ship-log's NEWEST entry carries the `**For you**` block.
# Newest = the greatest `## YYYY-MM-DD` heading, not the last one in the file:
# one live log had 07-15 written after 07-16. Presence, not quality — a hook
# cannot judge whether an Impact line is any good.
# A log with no dated entry at all passes: there is nothing to report yet.
carja_newest_entry_has_for_you() {
  local f="$1"
  [ -f "$f" ] || return 0
  # A staged change that only appends "Hook waiver" lines is the hooks' own
  # bookkeeping, not a ship report: carja upgrade writes one on every run.
  carja_staged_only_waiver_lines "$f" && return 0
  local newest
  newest="$(grep -Eo '^## [0-9]{4}-[0-9]{2}-[0-9]{2}' "$f" | sort | tail -1)"
  [ -z "$newest" ] && return 0
  awk -v head="$newest" '
    index($0, head) == 1 { inentry = 1; next }
    inentry && /^## [0-9]{4}-[0-9]{2}-[0-9]{2}/ { inentry = 0 }
    inentry && /^[[:space:]]*\*\*For you\*\*/ { found = 1 }
    END { exit(found ? 0 : 1) }
  ' "$f"
}

# Echo `"repos": { "<dir>": { "<key>": … } }` from the project's
# carja.config.json, for the nested code repository <dir>. Empty when unset.
carja_repo_setting() {
  local project="$1" repo="$2" key="$3"
  [ -f "$project/carja.config.json" ] || return 0
  node -e 'try{const c=require(process.argv[1]);const v=((c.repos||{})[process.argv[2]]||{})[process.argv[3]];if(v!=null)process.stdout.write(String(v))}catch(e){}' \
    "$project/carja.config.json" "$repo" "$key" 2>/dev/null || true
}

# Echo the project's verification command.
# Priority: carja.config.json "verify" → package.json "test" script → empty.
# In the outer layout ($1 = the code repository's work tree, $2 = the project
# root, $3 = the nested repository's directory name in the project):
# "repos" → "<dir>" → "verify" first, then the code repository's package.json.
# The project's own top-level "verify" is the outer repository's and is not used.
carja_verify_cmd() {
  local root="$1" project="${2:-$1}"
  local cmd=""
  if [ "$project" != "$root" ]; then
    cmd="$(carja_repo_setting "$project" "${3:-${root##*/}}" verify)"
  elif [ -f "$root/carja.config.json" ]; then
    cmd="$(node -e "try{process.stdout.write((require('$root/carja.config.json').verify||'').toString())}catch(e){}" 2>/dev/null || true)"
  fi
  if [ -z "$cmd" ] && [ -f "$root/package.json" ]; then
    if node -e "process.exit(require('$root/package.json').scripts&&require('$root/package.json').scripts.test?0:1)" 2>/dev/null; then
      cmd="npm test"
    fi
  fi
  printf '%s' "$cmd"
}

# Echo the project's EVAL command (Eval-Driven Law run-gate).
# Priority: carja.config.json "eval" → package.json "eval" script → empty.
# In the outer layout: "repos" → "<dir>" → "eval", as for the verify command.
carja_eval_cmd() {
  local root="$1" project="${2:-$1}"
  local cmd=""
  if [ "$project" != "$root" ]; then
    cmd="$(carja_repo_setting "$project" "${3:-${root##*/}}" eval)"
  elif [ -f "$root/carja.config.json" ]; then
    cmd="$(node -e "try{process.stdout.write((require('$root/carja.config.json').eval||'').toString())}catch(e){}" 2>/dev/null || true)"
  fi
  if [ -z "$cmd" ] && [ -f "$root/package.json" ]; then
    if node -e "process.exit(require('$root/package.json').scripts&&require('$root/package.json').scripts.eval?0:1)" 2>/dev/null; then
      cmd="npm run eval"
    fi
  fi
  printf '%s' "$cmd"
}

# True (0) if the repo tracks any eval file (same convention as carja_is_eval_file).
carja_has_eval_files() {
  local root="$1"
  git -C "$root" ls-files 2>/dev/null | grep -Eiq '(\.|_)(eval|evals)\.|(^|/)evals?/'
}

# ---------------------------------------------------------------------------
# The Goodhart boundary (F9).
#
# "All tests pass" is a gameable done-criterion, and the Test-Driven Law only
# proves a test CHANGE exists. It cannot tell a new test from a deleted one:
# `--diff-filter=ACM` never sees a deletion, and staging `.skip(` counts as a
# change. So the two cheapest moves an unattended agent has — delete the
# failing test, skip the failing test — both satisfied the gate. A third,
# gutting the assertions, satisfied it too.
#
# A done-criterion needs a boundary beside it: what the change must NOT do.
# These three helpers are that boundary, and they are deliberately syntactic —
# a hook cannot judge whether removing a test was right, only that it happened.

# Test-disabling markers, across the languages carja_is_test_file covers.
# Only ever matched against ADDED lines inside files that are already tests.
CARJA_SKIP_MARKER_RE='\.(skip|only|todo|failing)\(|\bx(it|test|describe)\(|@pytest\.mark\.skip|@unittest\.skip|\bpytest\.skip\(|#\[ignore\]|\bt\.Skip(Now)?\(|@Ignore\b|@Disabled\b'

# What counts as an assertion — the thing a test actually proves.
CARJA_ASSERT_RE='expect\(|\bassert|\.should\b|\bEXPECT_|\bASSERT_|XCTAssert|\bt\.(is|deepEqual|truthy|throws)\(|\.to\.(be|equal|deep)|pytest\.raises\(|\bt\.(Errorf?|Fatalf?)\(|\brequire\.[A-Z]'

# True (0) for a test file that is CODE. carja_is_test_file counts any path
# under test/, which is right for the TDD gate (a fixture change is a test
# change) and wrong for deletions: removing test/fixtures/data.json or
# test/README.md is not removing a test.
carja_is_test_code_file() {
  carja_is_test_file "$1" || return 1
  printf '%s\n' "$1" | grep -Eiq '\.(js|jsx|ts|tsx|mjs|cjs|py|go|rs|java|rb|php|c|h|cc|cpp|hpp|cs|swift|kt|kts|scala|ex|exs|dart|m|mm|vue|svelte)$'
}

# Echo staged test files that stop being tests, one per line: deleted outright,
# or RENAMED to a path that is no longer test code (`add.test.js.bak`,
# `docs/add.test.js.txt`). To the suite the second is the same as the first —
# the test simply stops running — and the delta review found it walked straight
# past a deletion-only check. Rename detection is forced on with -M, so an
# ordinary rename between test paths is not read as removing a test.
carja_deleted_test_files() {
  local root="$1" st a b
  git -C "$root" diff --cached --name-status -M --diff-filter=DR 2>/dev/null |
    while IFS=$'\t' read -r st a b; do
      [ -z "${a:-}" ] && continue
      case "$st" in
        D*) carja_is_test_code_file "$a" && printf '%s\n' "$a" ;;
        R*) carja_is_test_code_file "$a" && ! carja_is_test_code_file "$b" &&
              printf '%s (renamed to %s, which is not a test)\n' "$a" "$b" ;;
      esac
    done
}

# Echo the staged test paths the boundary checks must diff, one per line:
# every added, copied or modified test file, and for a RENAME both the old and
# the new path. Two reasons, both from the independent review (B6):
#   - status R is not in --diff-filter=ACM, so a test that was renamed AND
#     disabled in one commit never reached the checks at all;
#   - diffing only the new path of a rename shows the whole file as added, so
#     with diff.renames=false a pure rename read as new .skip( lines.
# Passing both paths with an explicit -M pairs them, whatever the config, and
# leaves only the lines that really changed.
carja_staged_test_paths() {
  local root="$1" st a b
  git -C "$root" diff --cached --name-status -M --diff-filter=ACMR 2>/dev/null |
    while IFS=$'\t' read -r st a b; do
      [ -z "${a:-}" ] && continue
      case "$st" in
        R*) carja_is_test_file "$b" && printf '%s\n%s\n' "$a" "$b" ;;
        *)  carja_is_test_file "$a" && printf '%s\n' "$a" ;;
      esac
    done
}

# Echo "file: marker" for each staged test file that ADDS a disabling marker.
# Arguments are the paths from carja_staged_test_paths.
carja_added_skip_markers() {
  local root="$1" f line hit seen=""
  shift
  [ "$#" -eq 0 ] && return 0
  # awk only labels each ADDED line with its file (from the +++ header); the
  # matching stays in grep -E, whose \b awk does not share.
  git -C "$root" diff --cached -M -U0 -- "$@" 2>/dev/null |
    awk '/^\+\+\+ /{f=substr($0,5); sub(/^b\//,"",f); next}
         /^---/{next}
         /^\+/{print f "\t" substr($0,2)}' |
    while IFS=$'\t' read -r f line; do
      case " $seen " in *" $f "*) continue ;; esac
      hit="$(printf '%s\n' "$line" | grep -Eo "$CARJA_SKIP_MARKER_RE" | head -1)"
      if [ -n "$hit" ]; then
        printf '%s: %s\n' "$f" "$hit"
        seen="$seen $f"
      fi
    done
}

# Echo the NET change in assertion count across the given staged test paths.
# Negative means this commit removed more proof than it added. Summed across
# files on purpose: moving assertions between test files nets to zero. One
# rename-paired diff, so a renamed file contributes only its real line changes.
carja_assertion_delta() {
  local root="$1" d a r
  shift
  if [ "$#" -eq 0 ]; then printf '0'; return 0; fi
  d="$(git -C "$root" diff --cached -M -U0 -- "$@" 2>/dev/null)"
  a="$(printf '%s\n' "$d" | grep -E '^\+' | grep -Ev '^\+\+\+' | grep -Ec "$CARJA_ASSERT_RE")"
  r="$(printf '%s\n' "$d" | grep -E '^-' | grep -Ev '^---' | grep -Ec "$CARJA_ASSERT_RE")"
  printf '%s' "$((a - r))"
}

# Echo how many ADDED lines across the given staged test paths are assertions
# (A4). A changed assertion counts: a fix that moves an expected value is
# +1 −1 and is honest red→green. A test edit that touches no assertion at all
# (a comment, an import, a renamed test) proves nothing about the code change
# beside it. Measured on 9,662 real commits before choosing this over a strict
# net gain, which also blocked the changed-expectation fixes (owner decision D1).
carja_assertion_lines_added() {
  local root="$1"
  shift
  if [ "$#" -eq 0 ]; then printf '0'; return 0; fi
  git -C "$root" diff --cached -M -U0 -- "$@" 2>/dev/null |
    grep -E '^\+' | grep -Ev '^\+\+\+' | grep -Ec "$CARJA_ASSERT_RE"
}

# ---------------------------------------------------------------------------
# Gate integrity (A5).
#
# The Goodhart boundary stops a change removing proof from the TESTS. The
# same move is open on every other gate: silence the type checker, hide a
# line from coverage, let a CI job fail green, script --no-verify, leave a
# TODO nobody will find. Each is one line, and an agent under pressure to go
# green reaches for it first (gstack review/gate-integrity.md RH-13/RH-14).
#
# Scope is the owner's decision D2, set on 9,662 real commits: line-level lint
# suppressions WITH a rule code (`# noqa: E402`, `eslint-disable-next-line x`)
# are ordinary work there and stay allowed. Counted per file as NET new
# occurrences, so editing a line that already carried a pragma is not a new one.

# True (0) for the files the integrity scan reads as code: product code that is
# not a test, not project state, not the framework.
carja_integrity_code_file() {
  case "$1" in .agents/*|carja/*) return 1 ;; esac
  carja_is_impl_file "$1"
}

# True (0) for a CI pipeline definition.
carja_is_ci_file() {
  printf '%s\n' "$1" | grep -Eq '^\.github/workflows/|(^|/)\.gitlab-ci[^/]*\.ya?ml$|^\.gitlab-ci/|^\.gitlab/'
}

# True (0) for a file a --no-verify line would run from: anything that is not
# documentation, a test, project state or the framework.
carja_integrity_script_file() {
  case "$1" in .agents/*|carja/*|AGENTS.md|*.md|*.mdx|*.rst|*.txt) return 1 ;; esac
  carja_is_test_file "$1" && return 1
  return 0
}

# Echo "file<TAB>finding" for each staged file that gains a gate-weakening line.
carja_integrity_findings() {
  local root="$1" f kind token net
  git -C "$root" diff --cached -M -U0 --no-color --src-prefix=a/ --dst-prefix=b/ 2>/dev/null | awk '
    function scan(line, sign,   k, t) {
      k = ""
      if (match(line, /@ts-(ignore|nocheck|expect-error)/)) k = "ts"
      else if (match(line, /#[[:space:]]*type:[[:space:]]*ignore/)) k = "typeignore"
      else if (match(line, /#[[:space:]]*noqa[[:space:]]*([^:[:space:]]|$)/)) k = "noqa"
      else if (match(line, /eslint-disable([^-]|$)/)) k = "eslint"
      else if (match(line, /pragma:[[:space:]]*no[[:space:]]*cover|(istanbul|c8|v8)[[:space:]]+ignore/)) k = "cover"
      if (k != "") bump(k, line, sign)
      if (match(line, /continue-on-error:[[:space:]]*true|allow_failure:[[:space:]]*true/)) bump("ci", line, sign)
      if (match(line, /--no-verify([^A-Za-z0-9_-]|$)/)) bump("noverify", line, sign)
      if (match(line, /(^|[^A-Za-z0-9_])(TODO|FIXME)([^A-Za-z0-9_]|$)/) &&
          line !~ /#[0-9]+|[A-Z][A-Z0-9]+-[0-9]+|https?:\/\/|![0-9]+|issues?\/[0-9]+/) bump("todo", line, sign)
    }
    function bump(k, line, sign,   key, t) {
      key = file SUBSEP k
      net[key] += sign
      if (sign > 0 && !(key in tok)) {
        t = substr(line, RSTART, RLENGTH); gsub(/^[^A-Za-z@#*\/-]+|[^A-Za-z0-9:)-]+$/, "", t)
        tok[key] = t
      }
    }
    /^\+\+\+ / { file = substr($0, 5); if (file == "/dev/null") file = ""; else sub(/^b\//, "", file); next }
    /^--- / { next }
    /^\+/ { if (file != "") scan(substr($0, 2), 1); next }
    /^-/ { if (file != "") scan(substr($0, 2), -1); next }
    END { for (key in net) if (net[key] > 0) { split(key, p, SUBSEP); printf "%s\t%s\t%s\n", p[1], p[2], tok[key] } }
  ' | sort | while IFS=$'\t' read -r f kind token; do
    [ -z "$f" ] && continue
    case "$kind" in
      ts|typeignore) carja_integrity_code_file "$f" && printf '%s\t%s (silences the type checker)\n' "$f" "$token" ;;
      noqa)          carja_integrity_code_file "$f" && printf '%s\t%s with no rule code (silences every lint rule)\n' "$f" "$token" ;;
      eslint)        carja_integrity_code_file "$f" && printf '%s\t%s with no -next-line (silences a whole block or file)\n' "$f" "$token" ;;
      cover)         carja_integrity_code_file "$f" && printf '%s\t%s (hides code from coverage)\n' "$f" "$token" ;;
      ci)            carja_is_ci_file "$f" && printf '%s\t%s (a failing job no longer fails the pipeline)\n' "$f" "$token" ;;
      noverify)      carja_integrity_script_file "$f" && printf '%s\t--no-verify (skips the git hooks)\n' "$f" ;;
      todo)          carja_integrity_code_file "$f" && printf '%s\t%s with no issue reference (#12, PROJ-12 or a link)\n' "$f" "$token" ;;
    esac
  done
}

# ---------------------------------------------------------------------------
# Protected paths (F12).
#
# "Build may not edit the acceptance conditions" is the one rule every
# plan/build/judge loop rests on, and we enforced it nowhere: a maker beat
# could edit the hooks that gate it, the rules that bind it, the sandbox that
# contains it, or the reviewer brief that judges it. The more a loop can
# rewrite its own constraints, the stricter the human review it needs — so
# this surface is frozen behind a logged, deliberate waiver.
#
# Scoped to the ENFORCEMENT surface only. Workflows, skills and project
# knowledge stay freely editable; freezing those would make the gate a tax.
carja_is_protected_path() {
  printf '%s\n' "$1" |
    grep -Eq '^\.agents/(hooks|rules|sandbox)/|^\.agents/skills/independent-review/'
}

# True (0) once the enforcement surface is COMMITTED. Until then the commit in
# hand is the install itself (`carja init` stages .agents/ wholesale), and
# blocking it would mean a fresh project cannot make its first commit. You
# cannot weaken a gate that does not exist yet; from the next commit on, every
# touch of these paths — add, modify, delete — is a change to the rules.
carja_enforcement_installed() {
  git -C "$1" cat-file -e HEAD:.agents/hooks/pre-commit 2>/dev/null
}

# Echo staged changes to protected paths, whatever their status. Deletions and
# renames matter as much as edits here: removing pre-commit disables the gate
# just as surely as rewriting it, and only a full name-status scan sees that.
# True (0) during a merge when the staged version of $2 (or its absence) is
# exactly MERGE_HEAD's.
carja_same_as_merge_head() {
  local root="$1" path="$2" staged theirs
  git -C "$root" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 || return 1
  staged="$(git -C "$root" rev-parse -q --verify ":$path" 2>/dev/null || echo absent)"
  theirs="$(git -C "$root" rev-parse -q --verify "MERGE_HEAD:$path" 2>/dev/null || echo absent)"
  [ "$staged" = "$theirs" ]
}

carja_protected_changes() {
  local root="$1" line status path
  carja_enforcement_installed "$root" || return 0
  git -C "$root" diff --cached --name-status --find-renames 2>/dev/null |
    while IFS=$'\t' read -r status path dest; do
      [ -z "${path:-}" ] && continue
      # A rename reports old and new; either side landing in a protected path
      # is a change to the enforcement surface.
      for candidate in "$path" "${dest:-}"; do
        [ -z "$candidate" ] && continue
        carja_is_protected_path "$candidate" || continue
        # During a merge, a protected file staged exactly as the merged branch
        # committed it was judged on that branch: this change did not write it.
        carja_same_as_merge_head "$root" "$candidate" && continue
        printf '%s (%s)\n' "$candidate" "$(printf '%s' "$status" | cut -c1)"
      done
    done
}

# True (0) if the staged diff of file $1 (absolute) only ADDS waiver lines.
carja_staged_only_waiver_lines() {
  local f="$1" dir root rel diff
  dir="$(dirname "$f")"
  root="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || return 1
  rel="${f#"$root"/}"
  diff="$(git -C "$root" diff --cached -U0 -- "$rel" 2>/dev/null | grep -E '^[+-]' | grep -Ev '^(\+\+\+|---) ')"
  [ -n "$diff" ] || return 1
  # Bookkeeping lines only: the hooks' own waiver lines, and the audit lines
  # `carja loop` appends (`- [<ISO time>] [loop] …`). Anything else is gated.
  printf '%s\n' "$diff" | grep -Ev '^\+- \[[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}\] Hook waiver \(' \
    | grep -Evq '^\+- \[[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z\] \[loop\] ' && return 1
  return 0
}

# Stage the ship-log when its only unstaged change is waiver lines, so a waiver
# is recorded in the commit it belongs to (or, for a push waiver, the next one)
# instead of leaving the tree dirty and needing a chore commit. A hand-written
# ship-log edit is never staged: then nothing is.
carja_stage_waiver_lines() {
  local root="$1" rel="carja/0-compass/ship-log.md" diff
  [ -f "$root/$rel" ] || return 0
  diff="$(git -C "$root" diff -U0 -- "$rel" 2>/dev/null | grep -E '^[+-]' | grep -Ev '^(\+\+\+|---) ')"
  [ -n "$diff" ] || return 0
  printf '%s\n' "$diff" | grep -Evq '^\+- \[[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}\] Hook waiver \(' && return 0
  git -C "$root" add -- "$rel" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# F8: observe mode. gates.<name> = "observe" in carja.config.json makes a policy
# gate log what it would have blocked and let the commit through, so a new or
# changed gate is judged on its false positives before it blocks anyone. The
# mode comes from the COMMITTED config (HEAD): a commit cannot relax its own
# gate. The gates that keep the gates honest always enforce.
CARJA_CORE_GATES=" goodhart integrity protected "

carja_gate_mode() {
  local gate="$1" root="${PROJECT_ROOT:-$(carja_repo_root)}" cfg m
  case "$CARJA_CORE_GATES" in *" $gate "*) echo enforce; return 0 ;; esac
  cfg="$(git -C "$root" show HEAD:carja.config.json 2>/dev/null)" || { echo enforce; return 0; }
  m="$(printf '%s' "$cfg" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{const v=(JSON.parse(s).gates||{})[process.argv[1]];process.stdout.write(v==="observe"?"observe":"enforce")}catch(e){process.stdout.write("enforce")}})' "$gate" 2>/dev/null)"
  [ "$m" = "observe" ] && echo observe || echo enforce
}

# True (0) when gate $1 must block. In observe mode: one log line in the git
# common dir (date, gate, branch, HEAD), a notice, and false.
carja_gate_blocks() {
  local gate="$1" log
  [ "$(carja_gate_mode "$gate")" = "observe" ] || return 0
  log="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/carja-gate-observe.log"
  printf '%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M')" "$gate" "$(git symbolic-ref -q --short HEAD 2>/dev/null)" "$(git rev-parse -q --short HEAD 2>/dev/null)" >> "$log"
  echo "👁  Carja $gate gate in observe mode: this commit would have been blocked (logged to $log)."
  return 1
}

# Append a waiver line to the ship-log so bypasses are auditable, never silent.
carja_log_waiver() {
  local root="$1" kind="$2" reason="$3"
  local log="$root/carja/0-compass/ship-log.md"
  [ -f "$log" ] || return 0
  printf -- '- [%s] Hook waiver (%s): %s\n' "$(date '+%Y-%m-%d %H:%M')" "$kind" "$reason" >> "$log"
}

# ---------------------------------------------------------------------------
# Verify-command trust store (E4).
#
# The Stop hook runs the project's declared verification command. Hooks BYPASS
# the permission system, so that command executes with no human in the loop —
# and it is read from a file inside the repo. A cloned or contributed repo can
# therefore name any command. The gate is that a declared command never runs
# until the operator has recorded it once:
#
#   carja trust-verify        (run from inside the repo)
#
# Store: $(carja_home)/verify-trust, one
# "realpath<TAB>sha256" line per repo, mode 0600, rewritten atomically. Editing
# the declared command changes its hash and invalidates trust until re-run.
# pre-push is deliberately NOT gated: the operator typed `git push`.

# The machine folder: $CARJA_HOME, else ~/.carja, else an existing ~/.conductor
# (a machine set up under 6.x keeps its consents). Mirrors src/names.js machineHome.
carja_home() {
  if [ -n "${CARJA_HOME:-}" ]; then printf '%s' "$CARJA_HOME"
  elif [ -n "${CONDUCTOR_HOME:-}" ]; then printf '%s' "$CONDUCTOR_HOME"
  elif [ ! -d "$HOME/.carja" ] && [ -d "$HOME/.conductor" ]; then printf '%s' "$HOME/.conductor"
  else printf '%s' "$HOME/.carja"
  fi
}

carja_trust_store() {
  printf '%s' "$(carja_home)/verify-trust"
}

carja_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    printf '%s' "$1" | sha256sum | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then
    printf '%s' "$1" | shasum -a 256 | cut -d' ' -f1
  else
    printf '%s' "$1" | openssl dgst -sha256 | awk '{print $NF}'
  fi
}

# Symlink-stable key for a repo root.
carja_trust_key() {
  (cd "$1" 2>/dev/null && pwd -P) || printf '%s' "$1"
}

# True (0) when $2 is the trusted verify command for repo root $1.
carja_verify_trusted() {
  local key hash store p h
  key="$(carja_trust_key "$1")"
  hash="$(carja_sha256 "$2")"
  store="$(carja_trust_store)"
  [ -f "$store" ] || return 1
  while IFS="$(printf '\t')" read -r p h; do
    [ "$p" = "$key" ] && [ "$h" = "$hash" ] && return 0
  done < "$store"
  return 1
}

# Record repo root $1 -> sha256($2), replacing any prior entry for that root.
# Also appends a grant record so a trust decision is never invisible.
carja_trust_verify_record() {
  local key hash store tmp p h log
  key="$(carja_trust_key "$1")"
  hash="$(carja_sha256 "$2")"
  store="$(carja_trust_store)"
  mkdir -p "$(dirname "$store")"
  tmp="$store.tmp.$$"
  : > "$tmp"
  chmod 600 "$tmp" 2>/dev/null || true
  if [ -f "$store" ]; then
    while IFS="$(printf '\t')" read -r p h; do
      [ "$p" = "$key" ] || printf '%s\t%s\n' "$p" "$h" >> "$tmp"
    done < "$store"
  fi
  printf '%s\t%s\n' "$key" "$hash" >> "$tmp"
  mv -f "$tmp" "$store"

  log="$(dirname "$store")/verify-trust-grants.log"
  [ -f "$log" ] || : > "$log"
  chmod 600 "$log" 2>/dev/null || true
  printf '%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$key" "$hash" "$2" >> "$log"
}
