#!/bin/sh
# prove_pre_push.sh -- RED PROVEN BEFORE GREEN IS BELIEVED, for .githooks/pre-push.
#
# A guard that has only ever been seen to pass is indistinguishable from a guard
# that cannot fail. This prover drives BOTH arms of .githooks/pre-push against a
# real `git push` into a real (scratch, bare) remote:
#
#   GREEN arms  -- a clean push must SUCCEED **and print its receipt**. A silent
#                  success is not evidence: a hook that never ran passes too.
#   RED arms    -- a private-record path in a commit MESSAGE, the same path in a
#                  FILE the commit ADDS, and a session trailer in a message must
#                  each be REFUSED, and the remote ref must NOT have moved.
#   DELETE arm  -- deleting a ref pushes no objects and must be ALLOWED.
#   MUTATION    -- the same refused push must SUCCEED with `--no-verify`. Without
#     CONTROL      this arm, every red above is equally consistent with "the push
#                  would have failed anyway", and the prover would prove nothing.
#
# ⛔ THE FIXTURES ARE NOT RETYPED. The forbidden shapes are read OUT OF THE GATE
#    SCRIPTS THEMSELVES (check_private_paths._EMPLOYER and
#    check_commit_trailers._SESSION_KEY), assembled at run time. Two reasons, and
#    the second is not style: a retyped fixture drifts silently when the gate's
#    list changes, AND this prover is a TRACKED FILE that the gate's own tree
#    ratchet scans -- spelling a private path here would make the prover trip the
#    gate it exists to drive.
#
# ⛔ THE SANDBOX IS REACHED BY ABSOLUTE PATH AND `git -C`, NEVER BY `cd`. A
#    fixture that reaches its sandbox by changing directory can, on any early
#    failure, run its git commands against THE REPOSITORY UNDER TEST.
#
# usage:  sh .githooks/prove_pre_push.sh
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
HOOK="$HERE/pre-push"
PATHS_GATE="$REPO/scripts/check_private_paths.py"
TRAILER_GATE="$REPO/scripts/check_commit_trailers.py"

fail=0
note() { printf '%s\n' "$*"; }
bad()  { printf 'FAIL %s\n' "$*"; fail=$((fail + 1)); }

[ -f "$HOOK" ]         || { note "FAIL: no $HOOK"; exit 2; }
[ -x "$HOOK" ]         || { note "FAIL: $HOOK is not executable -- it would be INERT on this platform"; exit 2; }
[ -f "$PATHS_GATE" ]   || { note "FAIL: no $PATHS_GATE"; exit 2; }
[ -f "$TRAILER_GATE" ] || { note "FAIL: no $TRAILER_GATE"; exit 2; }

PY=
for c in python3 python py; do
  if "$c" -c "" >/dev/null 2>&1; then PY="$c"; break; fi
done
[ -n "$PY" ] || { note "FAIL: no working python interpreter"; exit 2; }

# ---- fixtures, read out of the gates ---------------------------------------
# Loading a gate as a module runs no main(): both guard it behind __main__.
read_const() {
  "$PY" - "$1" "$2" <<'PYEOF'
import sys, types
src_path, expr = sys.argv[1], sys.argv[2]
mod = types.ModuleType("_gate_under_proof")
mod.__file__ = src_path
with open(src_path, encoding="utf-8") as fh:
    exec(compile(fh.read(), src_path, "exec"), mod.__dict__)
print(eval(expr, mod.__dict__))
PYEOF
}

PRIVATE_PATH=$(read_const "$PATHS_GATE" '_EMPLOYER[0] + "/notes/x.md"') || PRIVATE_PATH=
TRAILER_KEY=$(read_const "$TRAILER_GATE" '_SESSION_KEY') || TRAILER_KEY=
[ -n "$PRIVATE_PATH" ] || { note "FAIL: could not read the private-path fixture out of the gate"; exit 2; }
[ -n "$TRAILER_KEY" ]  || { note "FAIL: could not read the trailer key out of the gate"; exit 2; }

# The fixture must actually be forbidden, or every RED arm below is vacuous.
if "$PY" "$PATHS_GATE" --self-test >/dev/null 2>&1; then :; else
  note "FAIL: the private-paths gate's own self-test does not pass; nothing here is readable"
  exit 2
fi

# ---- sandbox ----------------------------------------------------------------
SBX=$(mktemp -d) || { note "FAIL: mktemp -d"; exit 2; }
cleanup() {
  case "${SBX:-}" in
    /*/*) [ -d "$SBX" ] && rm -rf -- "$SBX" ;;
    *) note "refusing to remove '${SBX:-<empty>}'" ;;
  esac
}
trap cleanup EXIT

# ---- the prover's git environment --------------------------------------------
# git hands a hook GIT_* variables: every commit hook gets GIT_INDEX_FILE (an
# absolute path under `git commit -a` and in a linked worktree), and in a linked
# worktree GIT_DIR as well; any caller can export either. `git -C <sandbox>`
# does not override them: every init, config, commit and push below would act
# on THAT repository or index. So every GIT_* variable but the identity ones is
# dropped before the first git call, and the drop is proven on a victim: a
# scratch repository is planted in GIT_DIR and GIT_INDEX_FILE, the drop runs
# again, and the victim must be byte-identical at the verdict. The FIRST drop,
# which guards the victim's own build, is proven the same way: an OUTER
# repository, written by hand (no git call, so no guard of its own), is exported
# in GIT_DIR and GIT_INDEX_FILE before it and must be byte-identical at the
# verdict too (GIT_INDEX_FILE is exported only to shadow the caller's index).
# (This block is the same text in both provers.)
drop_git_env() {
  for _gv in $(env | sed -n 's/^\(GIT_[A-Za-z0-9_]*\)=.*/\1/p'); do
    case "$_gv" in
      GIT_AUTHOR_NAME|GIT_AUTHOR_EMAIL|GIT_AUTHOR_DATE) ;;
      GIT_COMMITTER_NAME|GIT_COMMITTER_EMAIL|GIT_COMMITTER_DATE) ;;
      *) unset "$_gv" ;;
    esac
  done
}
victim_sum() {
  (cd "$VICTIM" && find . -type f | LC_ALL=C sort | while IFS= read -r _vf; do
     printf '%s ' "$_vf"; cksum < "$_vf"; done) | cksum
}
OUTER="$SBX/outer"
mkdir -p "$OUTER/.git/objects" "$OUTER/.git/refs/heads" && printf 'ref: refs/heads/main\n' > "$OUTER/.git/HEAD" \
  || { note "FAIL: the OUTER repository could not be written, so the first drop is unproven"; exit 2; }
outer_sum() {
  (cd "$OUTER" && find . | LC_ALL=C sort | while IFS= read -r _of; do
     printf '%s ' "$_of"; if [ -f "$_of" ]; then cksum < "$_of"; else echo; fi; done) | cksum
}
OUTER_BEFORE=$(outer_sum)
GIT_DIR="$OUTER/.git"; GIT_INDEX_FILE="$OUTER/.git/index"
export GIT_DIR GIT_INDEX_FILE
drop_git_env
VICTIM="$SBX/victim"
# gc.auto / maintenance.auto OFF: a commit otherwise starts `git maintenance run --auto --detach`, whose
# objects/maintenance.lock can outlive the commit and be read by VICTIM_BEFORE (a false victim red, 2026-12-04).
git init -q "$VICTIM" \
  && git -C "$VICTIM" -c user.name=victim -c user.email=victim@example.invalid -c commit.gpgsign=false \
       -c gc.auto=0 -c maintenance.auto=false \
       commit -q --allow-empty -m "the victim's only commit" \
  || { note "FAIL: the victim repository could not be built, so the prover's git environment is unproven"; exit 2; }
VICTIM_BEFORE=$(victim_sum)
GIT_DIR="$VICTIM/.git"; GIT_INDEX_FILE="$VICTIM/.git/index"
export GIT_DIR GIT_INDEX_FILE
drop_git_env

REMOTE="$SBX/remote.git"
W="$SBX/work"
git init -q --bare "$REMOTE"
mkdir -p "$W/.githooks" "$W/scripts"
git init -q "$W"
git -C "$W" symbolic-ref HEAD refs/heads/main
git -C "$W" config user.email prover@example.invalid
git -C "$W" config user.name  "pre-push prover"
git -C "$W" config commit.gpgsign false
git -C "$W" config core.autocrlf false
git -C "$W" config advice.pushUpdateRejected false
git -C "$W" remote add origin "$REMOTE"

# ONLY pre-push is installed. Installing commit-msg too would make the RED arms
# unbuildable: that hook refuses the very trailer this prover must commit.
cp "$HOOK" "$W/.githooks/pre-push"
chmod +x "$W/.githooks/pre-push"
cp "$PATHS_GATE" "$W/scripts/check_private_paths.py"
cp "$TRAILER_GATE" "$W/scripts/check_commit_trailers.py"
git -C "$W" config core.hooksPath .githooks

commit_file() { # <path> <content> <message>
  printf '%s\n' "$2" > "$W/$1"
  git -C "$W" add -- "$1"
  git -C "$W" commit -q --no-verify -F - <<EOF || bad "commit_file $1: the fixture's commit was not made"
$3
EOF
}

OUT="$SBX/out.txt"
run_push() { # <expected-exit> <label> <push args...>
  want=$1; label=$2; shift 2
  git -C "$W" push "$@" > "$OUT" 2>&1
  rc=$?
  if [ "$rc" -eq "$want" ]; then
    printf '  ok   %-22s exit=%s (expected %s)\n' "$label" "$rc" "$want"
    return 0
  fi
  printf '  FAIL %-22s exit=%s expected=%s\n' "$label" "$rc" "$want"
  sed 's/^/         | /' "$OUT"
  fail=$((fail + 1))
  return 1
}

expect_out() { # <label> <fixed string>
  if grep -qF -- "$2" "$OUT"; then
    printf '       +   %s: output carries "%s"\n' "$1" "$2"
  else
    bad "$1: output does NOT carry \"$2\""
    sed 's/^/         | /' "$OUT"
  fi
}

remote_tip() { git -C "$REMOTE" rev-parse --verify --quiet "refs/heads/$1" 2>/dev/null; }

note "prove_pre_push: every arm states its expected exit BEFORE it runs"
note "  sandbox: $SBX (never the repository under test)"
note ""

# ── ARM 1 ── first push of a new ref whose delta reaches the ROOT commit.
note "ARM 1  clean first push (new ref, root commit in the delta)   expect 0"
commit_file seed.txt "a role-worded line: the helm minuted it in its own brief" "seed: the clean base"
run_push 0 green-first-push origin main
expect_out green-first-push "pre-push OK"
expect_out green-first-push "MESSAGE ARM ONLY"
GOOD=$(git -C "$W" rev-parse HEAD)

# ── ARM 2 ── ordinary push onto an existing ref: a TWO-DOT range, so the gate's
# FILE arm runs. This is the positive control for ARM 5, which needs it.
note "ARM 2  clean push onto an existing ref (two-dot range)        expect 0"
commit_file clean2.txt "docs/QUEUE.md is a public path and stays" "clean: an added line the ruling permits"
run_push 0 green-two-dot origin main
expect_out green-two-dot "pre-push OK"
expect_out green-two-dot "delta against the remote tip"
expect_out green-two-dot "added lines scanned"
GOOD=$(git -C "$W" rev-parse HEAD)

# ── ARM 3 ── a NEW branch off an existing one: the merge-base arm.
note "ARM 3  clean push of a brand-new branch (merge-base arm)      expect 0"
git -C "$W" checkout -q -b feature
commit_file feat.txt "another seat's bank carries the superseded value" "feature: role-wording only"
run_push 0 green-new-branch origin feature
expect_out green-new-branch "merge-base with refs/remotes/origin/"
git -C "$W" checkout -q main

# ── ARM 3b ── row 292 (saltbench #534): a TAG NAMED origin/main on a new branch's FIRST commit. The hook's
#   default_remote_branch's fallback loop named the bare "origin/main", so the tag outranked refs/remotes/origin/main, the merge-base was
#   that first commit, and the commit, carrying a private path, was never scanned (3b-loop: exit 0 at the base hook, the branch landed).
#   3b-symref, with origin/HEAD set, passed at the base too: `symbolic-ref --short` disambiguates against the tag and hands back
#   "remotes/origin/main" (measured, git 2.48.1), so that arm is a REGRESSION PIN for the symref path, not a member of the defect.
for mode in loop symref; do
  note "ARM 3b-$mode  a tag named origin/main on a new branch's first commit  expect 1"
  [ "$mode" = symref ] && git -C "$W" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  git -C "$W" checkout -q -b "decoy-$mode"
  commit_file "leak3b-$mode.txt" "the record is at $PRIVATE_PATH" "decoy-$mode: the first commit"
  git -C "$W" tag origin/main
  commit_file "clean3b-$mode.txt" "nothing wrong with this line" "decoy-$mode: a clean second commit"
  run_push 1 "red-decoy-$mode" origin "decoy-$mode"
  expect_out "red-decoy-$mode" "private-record path"
  if [ -z "$(remote_tip "decoy-$mode")" ]; then
    printf '       +   red-decoy-%s: the branch did NOT reach the remote\n' "$mode"
  else
    bad "red-decoy-$mode: THE BRANCH REACHED THE REMOTE"
  fi
  git -C "$W" tag -d origin/main >/dev/null
  git -C "$W" checkout -q main
  git -C "$W" branch -q -D "decoy-$mode"
  [ "$mode" = symref ] && git -C "$W" symbolic-ref --delete refs/remotes/origin/HEAD
done

# ── ARM 3c ── a clean force-push that REWINDS the ref (paris's LOW-1 on #36).
#   The old remote tip still EXISTS in this clone, so an existence test picks `<old tip>..<new tip>`, which is EMPTY, and the gate
#   refuses clean content ("scanned ZERO commits"). The hook takes that range only when it holds a commit, and falls through if not.
#   3c-main rewinds the default branch (nothing is new to origin); 3c-branch rewinds a branch that keeps one commit of its own;
#   3c-leak is their control: a branch rewound and then given a leaking commit is still read, and refused.
note "ARM 3c-main  clean force-push that rewinds main                expect 0"
commit_file rewind.txt "a line pushed and then rewound away" "clean: a commit the next push rewinds"
run_push 0 green-pre-rewind origin main
git -C "$W" reset -q --hard "$GOOD"
run_push 0 green-rewind-main -f origin main
expect_out green-rewind-main "adds NO commit that origin does not already have"
[ "$(remote_tip main)" = "$GOOD" ] || bad "green-rewind-main: the remote ref is not at the earlier tip"
# Whatever happened above, the arms below start from the remote at the earlier tip.
git -C "$REMOTE" update-ref refs/heads/main "$GOOD"
git -C "$W" fetch -q origin
note "ARM 3c-branch  clean force-push that rewinds a branch          expect 0"
git -C "$W" checkout -q -b rewound
commit_file rw1.txt "nothing wrong with this line" "rewound: the commit that stays"
RWKEEP=$(git -C "$W" rev-parse HEAD)
commit_file rw2.txt "nothing wrong with this line either" "rewound: the commit that goes"
run_push 0 green-rewound-new origin rewound
git -C "$W" reset -q --hard "$RWKEEP"
run_push 0 green-rewind-branch -f origin rewound
expect_out green-rewind-branch "merge-base with refs/remotes/origin/"
[ "$(remote_tip rewound)" = "$RWKEEP" ] || bad "green-rewind-branch: the remote ref is not at the earlier tip"
git -C "$REMOTE" update-ref refs/heads/rewound "$RWKEEP"
note "ARM 3c-leak  a rewound branch with a new leak on top           expect 1"
commit_file rw3.txt "nothing wrong with this line" "rewound: pushed, then replaced"
run_push 0 green-rewound-next origin rewound
RWTIP=$(remote_tip rewound)
git -C "$W" reset -q --hard "$RWKEEP"
commit_file rwleak.txt "the record is at $PRIVATE_PATH" "rewound: a leak in the replacement"
run_push 1 red-rewound-leak -f origin rewound
expect_out red-rewound-leak "private-record path"
if [ "$(remote_tip rewound)" = "$RWTIP" ]; then
  printf '       +   red-rewound-leak: the remote ref did NOT move\n'
else
  bad "red-rewound-leak: THE REMOTE REF MOVED"
fi
git -C "$W" checkout -q main
git -C "$W" branch -q -D rewound

# ── ARM 3d ── a REWRITTEN ref whose old tip is still here is read over `old..new`, files and messages, not like a new ref. An ANCESTRY
#   test in the hook's first arm passes ARM 3c and lets all three of these reach the remote (driven, 2026-12-22): 3d-root has no
#   merge-base, so only its messages were read; 3d-stale takes its merge-base from this clone's OLD copy of main, which holds the
#   purged commit; 3d-tag names a blob, so `rev-list` fails and the hook said "adds NO commit". 3d-tag-new is the same object, a new tag.
note "ARM 3d-root  a branch rewritten from the root, a leak in a FILE expect 1"
git -C "$W" checkout -q -b rooted
commit_file root1.txt "nothing wrong with this line" "rooted: the branch before the rewrite"
run_push 0 green-rooted-new origin rooted
ROOTTIP=$(remote_tip rooted)
git -C "$W" checkout -q --orphan rooted-again
commit_file leak3d.txt "the record is at $PRIVATE_PATH" "rooted: rewritten from the root"
run_push 1 red-rooted-leak -f origin rooted-again:rooted
expect_out red-rooted-leak "private-record path"
[ -n "$ROOTTIP" ] && [ "$(remote_tip rooted)" = "$ROOTTIP" ] || bad "red-rooted-leak: THE REMOTE REF MOVED"
git -C "$W" checkout -q main
git -C "$W" branch -q -D rooted rooted-again

note "ARM 3d-stale  a branch rebased on a main that was purged       expect 1"
git -C "$W" checkout -q -b stale
commit_file stale1.txt "nothing wrong with this line" "stale: cut before the leak"
run_push 0 green-stale-new origin stale
STALETIP=$(remote_tip stale)
git -C "$W" checkout -q main
commit_file leak3d-main.txt "nothing wrong with this line" "see $PRIVATE_PATH for the note"
run_push 0 leak-reaches-main --no-verify origin main
git -C "$REMOTE" update-ref refs/heads/main "$GOOD"   # the purge; this clone does not fetch
git -C "$W" checkout -q stale
git -C "$W" rebase -q main || bad "red-stale-rebase: the fixture's rebase failed"
run_push 1 red-stale-rebase -f origin stale
expect_out red-stale-rebase "private-record path"
[ -n "$STALETIP" ] && [ "$(remote_tip stale)" = "$STALETIP" ] || bad "red-stale-rebase: THE REMOTE REF MOVED"
git -C "$W" checkout -q main
git -C "$W" branch -q -D stale
git -C "$W" reset -q --hard "$GOOD"
git -C "$W" fetch -q origin

note "ARM 3d-tag  a tag moved to a blob, and a new tag of a blob     expect 1"
git -C "$W" tag moved3d
run_push 0 green-light-tag origin refs/tags/moved3d
BLOB3D=$(printf 'a blob that only a tag names: %s\n' "$PRIVATE_PATH" | git -C "$W" hash-object -w --stdin)
git -C "$W" update-ref refs/tags/moved3d "$BLOB3D"
git -C "$W" update-ref refs/tags/new3d "$BLOB3D"
run_push 1 red-tag-to-blob -f origin refs/tags/moved3d
expect_out red-tag-to-blob "does not name a commit"
run_push 1 red-new-blob-tag origin refs/tags/new3d
expect_out red-new-blob-tag "does not name a commit"
if git -C "$REMOTE" cat-file -e "$BLOB3D" 2>/dev/null; then bad "red-tag-to-blob: THE BLOB REACHED THE REMOTE"
else printf '       +   red-tag-to-blob, red-new-blob-tag: the blob did NOT reach the remote\n'; fi
git -C "$W" tag -d moved3d new3d >/dev/null

# ── ARM 3e ── the TEXT OF AN ANNOTATED TAG. No range of commits holds it, so no range can read it: a tag pushed over a clean commit
#   carried any text to the remote. A MOVED tag was refused before 2026-12-22 only because its range was empty (a reader's MED on #38).
#   3e-moved is that push; 3e-main names a commit that origin has, where the hook used to stop at "adds NO commit"; 3e-inner is a clean
#   tag of a leaking tag (both objects are sent); 3e-nul holds a byte no commit message may hold, so the text can not be read; 3e-clean is the control: a clean tag, new,
#   re-annotated or on main (a release), is read and passes.
tag_text() { # <name> <object> <text>
  git -C "$W" tag -f -a "$1" -F - "$2" >/dev/null <<EOF
$3
EOF
}
tag_absent() { # <label> <tag name in $W>
  _to=$(git -C "$W" rev-parse --verify --quiet "refs/tags/$2") || { bad "$1: the fixture has no tag $2"; return; }
  if git -C "$REMOTE" cat-file -e "$_to" 2>/dev/null; then bad "$1: THE TAG OBJECT REACHED THE REMOTE"
  else printf '       +   %s: the tag object did NOT reach the remote\n' "$1"; fi
}
note "ARM 3e-clean  a clean annotated tag, new and re-annotated      expect 0"
git -C "$W" checkout -q -b tagged
commit_file tagged.txt "nothing wrong with this line" "tagged: a clean commit ahead of main"
run_push 0 green-tagged-branch origin tagged
tag_text t3e HEAD "a clean release note"
run_push 0 green-tag-new origin refs/tags/t3e
expect_out green-tag-new "text of the annotated tag"
tag_text t3e HEAD "a clean release note, written again"
run_push 0 green-tag-again -f origin refs/tags/t3e
expect_out green-tag-again "text of the annotated tag"
tag_text c3e "$GOOD" "a clean release note on main"
run_push 0 green-tag-on-main origin refs/tags/c3e
expect_out green-tag-on-main "text of the annotated tag"
expect_out green-tag-on-main "adds NO commit that origin does not already have"
note "ARM 3e-moved  the same tag, re-annotated with a private path   expect 1"
tag_text t3e HEAD "see $PRIVATE_PATH for the note"
run_push 1 red-tag-moved -f origin refs/tags/t3e
expect_out red-tag-moved "private-record path"
tag_absent red-tag-moved t3e
note "ARM 3e-new  a new tag with a private path in its text          expect 1"
tag_text n3e HEAD "see $PRIVATE_PATH for the note"
run_push 1 red-tag-new origin refs/tags/n3e
expect_out red-tag-new "private-record path"
tag_absent red-tag-new n3e
note "ARM 3e-main  the same on a commit that origin already has      expect 1"
tag_text m3e "$GOOD" "see $PRIVATE_PATH for the note"
run_push 1 red-tag-main origin refs/tags/m3e
expect_out red-tag-main "private-record path"
tag_absent red-tag-main m3e
note "ARM 3e-session  a session trailer in a tag's text              expect 1"
tag_text s3e HEAD "${TRAILER_KEY}: 0123456789abcdef"
run_push 1 red-tag-session origin refs/tags/s3e
expect_out red-tag-session "session trailer/URL in its text"
tag_absent red-tag-session s3e
note "ARM 3e-inner  a clean tag of a leaking tag                     expect 1"
N3E=$(git -C "$W" rev-parse refs/tags/n3e)
tag_text o3e "$N3E" "a clean note over another tag"
run_push 1 red-tag-inner origin refs/tags/o3e
expect_out red-tag-inner "private-record path"
tag_absent red-tag-inner o3e
note "ARM 3e-nul  a text the hook cannot hand to the gate           expect 1"
H3E=$(git -C "$W" rev-parse HEAD)
Z3E=$(printf 'object %s\ntype commit\ntag z3e\ntagger p <p@example.invalid> 1700000000 +0000\n\nfirst\000see %s\n' "$H3E" "$PRIVATE_PATH" \
  | git -C "$W" hash-object -t tag -w --stdin --literally) && git -C "$W" update-ref refs/tags/z3e "$Z3E" || bad "red-tag-nul: the fixture's tag was not made"
run_push 1 red-tag-nul origin refs/tags/z3e
expect_out red-tag-nul "is not clean, or could not be read"
tag_absent red-tag-nul z3e
# What passed unread before (a reader's line 78 on #38): the shapes that only the trailer gate holds, for no CI job reads a tag; a text that holds
#   a gate's own record mark, which cuts the message there; a tool that FAILS (its status is not "nothing found"); a loop that stops short of the commit.
note "ARM 3e-shapes  the session shapes of the trailer gate          expect 1"
LOWKEY=$(printf '%s' "$TRAILER_KEY" | tr 'A-Z' 'a-z'); CHAT_HOST=claude.ai
tag_text u3e HEAD "$LOWKEY : 0123456789abcdef"
run_push 1 red-tag-lowkey origin refs/tags/u3e
expect_out red-tag-lowkey "carry a forbidden trailer"
expect_out red-tag-lowkey "is not clean, or could not be read"
tag_absent red-tag-lowkey u3e
tag_text v3e HEAD "the talk is at https://$CHAT_HOST/chat/0123456789abcdef"
run_push 1 red-tag-chat origin refs/tags/v3e
expect_out red-tag-chat "carry a forbidden trailer"
expect_out red-tag-chat "is not clean, or could not be read"
tag_absent red-tag-chat v3e
note "ARM 3e-mark  a gate's record mark, then a private path         expect 1"
for m in PATH JAS; do   # after each mark, the one leak that only the gate of that mark would have read
  leak=$PRIVATE_PATH; [ "$m" = PATH ] || leak="https://$CHAT_HOST/chat/0123456789abcdef"
  tag_text "w3e$m" HEAD "a note
@@${m}COMMIT@@
see $leak"
  run_push 1 "red-tag-mark-$m" origin "refs/tags/w3e$m"
  expect_out "red-tag-mark-$m" "holds the record mark of a gate"
  tag_absent "red-tag-mark-$m" "w3e$m"
done
note "ARM 3e-tools  grep fails, then sed fails, in the hook          expect 1"
REAL_PATH=$PATH
for t in grep sed; do mkdir -p "$SBX/no-$t"; printf '#!/bin/sh\nexit 2\n' > "$SBX/no-$t/$t"; chmod +x "$SBX/no-$t/$t"; done
if "$SBX/no-grep/grep" x /dev/null; [ $? -eq 2 ]; then :; else bad "red-tag-no-grep: the failing grep does not run"; fi
PATH="$SBX/no-grep:$REAL_PATH"; git -C "$W" push origin refs/tags/s3e > "$OUT" 2>&1; rc=$?; PATH=$REAL_PATH
if [ "$rc" -eq 1 ]; then printf '  ok   %-22s exit=%s (expected 1)\n' red-tag-no-grep "$rc"; else printf '  FAIL %-22s exit=%s expected=1\n' red-tag-no-grep "$rc"; fail=$((fail + 1)); fi
expect_out red-tag-no-grep "could not be read"
tag_absent red-tag-no-grep s3e
tag_text o3e "$N3E" "a clean note over another tag"
PATH="$SBX/no-sed:$REAL_PATH"; git -C "$W" push origin refs/tags/o3e > "$OUT" 2>&1; rc=$?; PATH=$REAL_PATH
if [ "$rc" -eq 1 ]; then printf '  ok   %-22s exit=%s (expected 1)\n' red-tag-no-sed "$rc"; else printf '  FAIL %-22s exit=%s expected=1\n' red-tag-no-sed "$rc"; fail=$((fail + 1)); fi
expect_out red-tag-no-sed "does not lead to its commit"
tag_absent red-tag-no-sed o3e
note "ARM 0-gates  a gate is not in the working tree                 expect 1"
for g in check_private_paths.py check_commit_trailers.py; do
  mv "$W/scripts/$g" "$SBX/$g.away" || bad "red-no-gate: $g could not be moved away"
  run_push 1 "red-no-${g%.py}" origin HEAD:refs/heads/nogate
  expect_out "red-no-${g%.py}" "$g is not in this working tree"
  mv "$SBX/$g.away" "$W/scripts/$g"
done
note "ARM 1-tools  grep fails over a commit's session trailer        expect 1"
git -C "$W" checkout -q -b nogrep "$GOOD"
commit_file nogrep.txt "nothing wrong with this line" "nogrep: a trailer in the message

${TRAILER_KEY}: 0123456789abcdef"
PATH="$SBX/no-grep:$REAL_PATH"; git -C "$W" push origin nogrep > "$OUT" 2>&1; rc=$?; PATH=$REAL_PATH
if [ "$rc" -eq 1 ]; then printf '  ok   %-22s exit=%s (expected 1)\n' red-commit-no-grep "$rc"; else printf '  FAIL %-22s exit=%s expected=1\n' red-commit-no-grep "$rc"; fail=$((fail + 1)); fi
expect_out red-commit-no-grep "could not be read"
[ -z "$(remote_tip nogrep)" ] && printf '       +   red-commit-no-grep: the ref did NOT reach the remote\n' || bad "red-commit-no-grep: THE REF REACHED THE REMOTE"
git -C "$W" checkout -q tagged
git -C "$W" tag -d t3e c3e n3e m3e s3e o3e z3e u3e v3e w3ePATH w3eJAS >/dev/null

# ── ARM 3f ── TWO REFS IN ONE PUSH, the leak in the second line and then in the first: every line is read, and one refusal stops both.
note "ARM 3f  two refs in one push, one of them leaks                expect 1"
git -C "$W" checkout -q -b two-clean "$GOOD"
commit_file two1.txt "nothing wrong with this line" "two: the clean one"
git -C "$W" checkout -q -b two-leak "$GOOD"
commit_file two2.txt "the record is at $PRIVATE_PATH" "two: the leaking one"
for order in "a-clean b-leak" "a-leak b-clean"; do   # git sends the refs in the order of their names at the remote
  first=${order%% *}; second=${order##* }
  run_push 1 "red-two-refs" origin "two-${first#a-}:$first" "two-${second#b-}:$second"
  expect_out red-two-refs "private-record path"
  [ -z "$(remote_tip "$first")$(remote_tip "$second")" ] || bad "red-two-refs ($order): A REF REACHED THE REMOTE"
done

# ── ARM 3g ── THE REMOTE'S TIP IS NOT IN THIS CLONE (somebody else rewrote the ref). `old..new` cannot be read, so the push is read like
#   a new ref: a leak in it is refused, a clean one passes.
note "ARM 3g  the remote's tip is unknown to this clone              expect 1, 0"
UNKNOWN=$(git -C "$REMOTE" -c user.name=other -c user.email=other@example.invalid commit-tree "$GOOD^{tree}" -p "$GOOD" -m "written elsewhere")
git -C "$REMOTE" update-ref refs/heads/elsewhere "$UNKNOWN"
if git -C "$W" cat-file -e "$UNKNOWN" 2>/dev/null; then bad "unknown-tip: the fixture's commit is in the clone, so this arm tests nothing"; fi
run_push 1 red-unknown-tip -f origin two-leak:elsewhere
expect_out red-unknown-tip "private-record path"
[ -n "$UNKNOWN" ] && [ "$(remote_tip elsewhere)" = "$UNKNOWN" ] || bad "red-unknown-tip: THE REMOTE REF MOVED"
run_push 0 green-unknown-tip -f origin two-clean:elsewhere
expect_out green-unknown-tip "merge-base with refs/remotes/origin/"

# ── ARM 3h ── A REMOTE-TRACKING REF THIS CLONE CANNOT READ. "What origin does not have" cannot be listed; the error printed nothing, and
#   the hook read nothing as "adds NO commit". The pushed branch has no merge-base with main, which is what leads to that list.
note "ARM 3h  a broken remote-tracking ref, a leak on a new root     expect 1"
git -C "$W" checkout -q --orphan broken3h
commit_file broken3h.txt "nothing wrong with this line" "see $PRIVATE_PATH for the note"
BROKEN3H="$W/.git/refs/remotes/origin/broken3h-ref"
printf '%s\n' 1234567890123456789012345678901234567890 > "$BROKEN3H"
if git -C "$W" rev-list -n 1 HEAD --not --remotes=origin >/dev/null 2>&1; then bad "red-broken-ref: this git lists past the broken ref, so the arm tests nothing"; fi
run_push 1 red-broken-ref origin broken3h
expect_out red-broken-ref "cannot list the commits that origin does not have"
[ -z "$(remote_tip broken3h)" ] || bad "red-broken-ref: THE REF REACHED THE REMOTE"
rm -f -- "$W/.git/refs/remotes/origin/broken3h-ref"
git -C "$W" checkout -q main
git -C "$W" branch -q -D tagged two-clean two-leak broken3h

# ── ARM 4 ── a private-record path in a COMMIT MESSAGE.
note "ARM 4  private path in a commit MESSAGE                       expect 1"
BEFORE_TIP=$(remote_tip main)
commit_file ok4.txt "nothing wrong with this line" "see $PRIVATE_PATH for the note"
BADSHA=$(git -C "$W" rev-parse HEAD)
run_push 1 red-message-path origin main
expect_out red-message-path "private-record path"
expect_out red-message-path "PUSH REFUSED by .githooks/pre-push"
if [ "$(remote_tip main)" = "$BEFORE_TIP" ]; then
  printf '       +   red-message-path: the remote ref did NOT move\n'
else
  bad "red-message-path: THE REMOTE REF MOVED -- the refusal did not stop the objects"
fi
git -C "$W" reset -q --hard "$GOOD"

# ── ARM 5 ── the same path in a FILE the commit ADDS (the arm a message-only
#             check is structurally blind to).
note "ARM 5  private path in an ADDED FILE LINE                     expect 1"
commit_file leak5.txt "the record is at $PRIVATE_PATH" "docs: a clean message over a dirty line"
run_push 1 red-file-path origin main
expect_out red-file-path "private-record path"
if [ "$(remote_tip main)" = "$BEFORE_TIP" ]; then
  printf '       +   red-file-path: the remote ref did NOT move\n'
else
  bad "red-file-path: THE REMOTE REF MOVED"
fi
git -C "$W" reset -q --hard "$GOOD"

# ── ARM 6 ── a session trailer in a commit message. Built from the gate's own
#             key so it cannot drift, and committed --no-verify because the
#             commit-msg hook is deliberately not installed in the sandbox.
note "ARM 6  session trailer in a commit message                    expect 1"
printf 'x\n' > "$W/t6.txt"
git -C "$W" add -- t6.txt
git -C "$W" commit -q --no-verify -F - <<EOF
docs: a commit whose message carries the forbidden trailer

Co-Authored-By: somebody <nobody@example.invalid>
${TRAILER_KEY}: 0123456789abcdef
EOF
TRAILER_SHA=$(git -C "$W" rev-parse --short HEAD)
run_push 1 red-session-trailer origin main
expect_out red-session-trailer "session trailer/URL in its message"
expect_out red-session-trailer "$TRAILER_SHA"
if [ "$(remote_tip main)" = "$BEFORE_TIP" ]; then
  printf '       +   red-session-trailer: the remote ref did NOT move\n'
else
  bad "red-session-trailer: THE REMOTE REF MOVED"
fi
git -C "$W" reset -q --hard "$GOOD"

# ── ARM 7 ── deleting a ref sends no objects and must be allowed.
note "ARM 7  deleting a remote ref (local sha all zeros)            expect 0"
run_push 0 delete-allowed origin --delete feature
expect_out delete-allowed "is being DELETED"

# ── ARM 8 ── THE MUTATION CONTROL. Every RED above is only evidence if the same
#             push SUCCEEDS once the hook is out of the way.
note "ARM 8  mutation control: the refused push, with --no-verify   expect 0"
git -C "$W" checkout -q -b mutation-control "$BADSHA"
run_push 0 mutation-control origin --no-verify mutation-control
if [ -n "$(remote_tip mutation-control)" ]; then
  printf '       +   mutation-control: the SAME commit lands once the hook is bypassed\n'
  printf '           => every refusal above was the hook'"'"'s, not an accident of the fixture\n'
else
  bad "mutation-control: the bypassed push did not land -- the RED arms prove nothing"
fi
git -C "$W" checkout -q main

# The victim planted beside the sandbox must be untouched (see "the prover's git environment").
[ "$(victim_sum)" = "$VICTIM_BEFORE" ] \
  || bad "the prover WROTE to the repository GIT_DIR named (the planted victim changed): a git call inherited the caller's GIT_* variables"
[ "$(outer_sum)" = "$OUTER_BEFORE" ] \
  || bad "the prover WROTE to the OUTER repository planted before the first drop: a git call before the victim's export inherited GIT_*"

note ""
if [ "$fail" -eq 0 ]; then
  note "prove_pre_push: PASS -- each clean push SUCCEEDS and prints its receipt,"
  note "  a clean rewind among them; 3 distinct leak shapes (message path, added-line path,"
  note "  session trailer) are each REFUSED with the remote ref unmoved; a delete"
  note "  is allowed; and the mutation control lands the same commit with the hook"
  note "  bypassed, so the refusals are attributable to the hook."
  exit 0
fi
note "prove_pre_push: FAILED ($fail arm(s))"
exit 1
