#!/usr/bin/env python3
"""PR titles and bodies are not git objects. Nothing scanned them.

WHY THIS EXISTS (desk row I(a), commissioned from a sibling seat's audit)
-------------------------------------------------------------------------
The firewall gate beside this file scans commit messages, added lines, the
whole tree, and all of message history — four arms over GIT OBJECTS. A pull
request's TITLE and BODY are none of those: they live only in the forge's
database, they are the prose a reader actually sees first on the public repo
page, and they are EDITABLE FOREVER. The most-read public prose surface was
the one surface no arm covered. Measured before this shipped: one PR body in
this fleet carried a private-record path for five days (found 08/30) while
every git-object arm stayed green, because no git object ever contained it.

THE FOURTH DOOR (same audit, item (f)): a push to the BASE branch fires no
run for the PRs that target it, so a PR can sit green and MERGEABLE while
every one of its verdicts is about a base that no longer exists. Status is a
claim about a PAIR of refs at a moment; the pair moves and the status does
not. So this arm never reads status alone — it re-reads the REFS on every
run and says which object each verdict is actually about (REF-vs-RUN).

WHY IT RUNS FROM THE PUSH WORKFLOW AND NOT A pull_request TRIGGER: the
pull_request event fires on the PR's OWN pushes; it does not fire when the
base moves, and it does not fire when someone EDITS a description after the
checks are green. A push-triggered sweep of ALL open PRs re-reads everything
the forge currently says, every time anything lands — the only cadence that
closes both doors. (The event payload is deliberately never read: a
schedule-triggered run has none, and a guard scoped wider than its event set
fails open — measured in this fleet, 08/30.)

THE SESSION ARM (ported from jyh/salt, 2026-12-18): a chat-session URL reached a
public PR body and every arm here was green, because this gate read private-record
PATHS and nothing else. The harness that opens PRs instructs every description
to END with its session URL, so every seat that opens a PR meets this. The
commit-trailer gate already owned the session shapes for commit messages; the
same list now reads PR titles and bodies, and a finding names the PR and the
surface but NEVER echoes the matched text, because a CI log on a public repo is
public too.

THE EDITED DOOR (ported from jyh/salt, 2026-12-18): this check became a REQUIRED
status check on the default branch, so a red one now BLOCKS the merge. The
remedy for forge-side prose is an EDIT on the forge, and an edit is not a
push: `pull_request` defaults to opened/synchronize/reopened, so the fix that
cleared the finding fired no run and its author sat blocked after doing
exactly what this gate told them to. The workflow now lists `edited`, and the
remedy printed below is DERIVED FROM THE WORKFLOW'S BYTES (edited_trigger_armed)
rather than asserted -- it promises a re-run only where the trigger says so,
and the self-test reds if this repository's trigger drops it.

SHAPES: imported from the sibling gate, never re-typed. A fixture is a
snapshot of a vocabulary; a copied pattern list is a stale fixture the day
the sibling moves. One list, one owner, two readers.
"""

from __future__ import annotations

import argparse
import contextlib
import hashlib
import io
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_private_paths as gate  # noqa: E402  (the pattern owner)
import check_commit_trailers as trailers  # noqa: E402  (the session-shape owner)


def self_id() -> str:
    try:
        return hashlib.sha256(
            pathlib.Path(__file__).read_bytes()).hexdigest()[:16]
    except OSError:
        return "unreadable"


def scan_description(number, title: str, body: str):
    """Findings for one PR's forge-side prose, via the sibling gate's scan."""
    rows = [(f"PR #{number} TITLE", title or ""),
            (f"PR #{number} BODY", body or "")]
    return gate.scan(rows)


def scan_session(number, title: str, body: str):
    """Chat-session trailers and URLs in one PR's forge-side prose, via the
    commit-trailer gate's FORBIDDEN list. Imported, never re-typed."""
    rows = [(f"PR #{number} TITLE", title or ""),
            (f"PR #{number} BODY", body or "")]
    return trailers.scan(rows)


def session_finding_lines(rows) -> list[str]:
    """Name the PR, the surface and the shape, NEVER the matched text: echoing
    a session URL into a public CI log would republish it."""
    return [f"  {where}: {what}" for where, what, _line in rows]


def ref_vs_run(head_sha: str, run_sha, run_green, behind_by) -> str:
    """One line saying WHICH OBJECT the PR's verdict is about. Pure, so the
    self-test drives every branch without a forge.

    Never a bare status: a status is a claim about a (head, base) pair at a
    moment, and only the refs say whether that moment is this one."""
    if run_sha is None:
        return "NO RUN on the current head — any green you see is about an OLDER head"
    if run_sha != head_sha:
        return (f"RUN-vs-REF MISMATCH — latest run is on {run_sha[:8]}, head is "
                f"{head_sha[:8]}: the verdict is about a DIFFERENT object")
    if run_green and isinstance(behind_by, int) and behind_by > 0:
        return (f"GREEN BUT STALE — head verdict is green, but the base has moved "
                f"{behind_by} commit(s) since (a base move fires no run): the green "
                f"is about a base that no longer exists")
    if not run_green:
        return "run on current head NOT green"
    return "current — run is on this head and the base has not moved"


def _gh(args: list[str]):
    out = subprocess.run(["gh", "api"] + args, capture_output=True, text=True,
                         encoding="utf-8")
    if out.returncode != 0:
        raise RuntimeError(out.stderr.strip()[:200])
    return json.loads(out.stdout)


_WORKFLOW = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..",
                         ".github", "workflows", "scrub.yml")


_DEFAULT_TYPES = frozenset({"opened", "synchronize", "reopened"})
_REQUIRED_TYPES = _DEFAULT_TYPES | {"edited"}


def _no_comment(line: str) -> str:
    """A YAML comment is not configuration. None of the values read here can
    contain `#`, so everything from the first one is dropped."""
    return line.split("#", 1)[0]


def pull_request_types(path: str = _WORKFLOW):
    """The Scrub workflow's `pull_request` activity types, as a frozenset: the
    list it declares, or the Actions DEFAULTS when it declares none -- `types:`
    REPLACES the defaults, so the SET matters and not only one member. None when
    no such trigger can be read here: an unreadable workflow is not an unarmed
    one. READ FROM THE WORKFLOW'S BYTES, never asserted, and comments are
    dropped first (a non-author read found `# edited ...` reading as armed)."""
    try:
        with open(path, encoding="utf-8") as fh:
            lines = [_no_comment(l) for l in fh.read().splitlines()]
    except OSError:
        return None
    for i, line in enumerate(lines):
        if line.rstrip() != "  pull_request:":
            continue
        types, in_types = None, False
        for nxt in lines[i + 1:]:
            s = nxt.strip()
            if not s:
                continue
            if not nxt.startswith("    "):
                break  # the next trigger or a top-level key
            if in_types:
                if s.startswith("- "):
                    types.add(s[2:].strip().strip("'\""))
                    continue
                in_types = False
            if s.startswith("types:"):
                inline = s[len("types:"):].strip()
                types = set(re.findall(r"[a-z_]+", inline))
                in_types = not inline
        return frozenset(types) if types is not None else _DEFAULT_TYPES
    return None


def edited_trigger_armed(path: str = _WORKFLOW):
    """True when a PR title/body edit re-runs this check (the trigger lists
    `edited`), False when it does not, None when the trigger is unreadable.
    This is the question the REMEDY needs; the self-test asks the wider one."""
    types = pull_request_types(path)
    return None if types is None else "edited" in types


def rerun_note_lines(armed) -> list[str]:
    """What an author does about the RED once the prose is fixed. A title or
    body edit is not a push, so whether it re-runs this check is a property of
    the workflow's trigger, passed in as `armed`."""
    head = ["", "Where this check is REQUIRED for merge, a red one blocks it."]
    if armed is True:
        return head + [
            "Saving the edit on the forge fires a fresh Scrub run by itself (the",
            "workflow listens for `edited`). If none appears within a minute:",
            "  gh run rerun <run-id> --failed"]
    why = ("the workflow's pull_request types do not list `edited`"
           if armed is False else "the workflow could not be read from here")
    return head + [
        f"A title or body edit fires NO run here ({why}).",
        "After the edit, re-run the failed job:  gh run rerun <run-id> --failed",
        "Never push an empty commit to re-trigger it."]


def open_mode(repo: str) -> int:
    """Scan every OPEN PR's title+body; disclose REF-vs-RUN for each."""
    try:
        prs = _gh([f"repos/{repo}/pulls?state=open&per_page=100"])
    except RuntimeError as e:
        print(f"FAIL [pr-gate {self_id()}]: could not list open PRs: {e}\n"
              "      An unreadable forge is not a clean forge.")
        return 1
    bad = []
    sess = []
    notes = []
    for pr in prs:
        n = pr["number"]
        bad += scan_description(n, pr.get("title"), pr.get("body"))
        sess += scan_session(n, pr.get("title"), pr.get("body"))
        head = pr["head"]["sha"]
        base_ref = pr["base"]["ref"]
        run_sha = run_green = None
        behind = None
        try:
            runs = _gh([f"repos/{repo}/commits/{head}/check-runs?per_page=50"])
            checks = runs.get("check_runs", [])
            if checks:
                run_sha = head
                run_green = all(c.get("conclusion") in ("success", "skipped", "neutral")
                                for c in checks if c.get("status") == "completed") \
                    and any(c.get("status") == "completed" for c in checks)
            cmp_ = _gh([f"repos/{repo}/compare/{head}...{base_ref}"])
            behind = cmp_.get("ahead_by")  # base commits the head has not seen
        except RuntimeError as e:
            notes.append(f"  PR #{n}: REF-vs-RUN unreadable ({e}) — reported, not assumed current")
            continue
        notes.append(f"  PR #{n} head {head[:8]} vs base {base_ref}: "
                     + ref_vs_run(head, run_sha, bool(run_green), behind))
    if bad:
        print(f"FAIL [pr-gate {self_id()}]: {len(bad)} private-record path(s) in "
              f"OPEN PR descriptions — the forge-side prose, not any git object.\n")
        print("\n".join(gate.finding_lines(bad)))
        print("\nA PR description is EDITABLE: rewrite the reference as a ROLE or a")
        print("bare filename directly on the forge. No push required.")
    if sess:
        print(f"FAIL [pr-gate {self_id()}]: {len(sess)} chat-session trailer/URL "
              f"finding(s) in OPEN PR descriptions (matched text withheld: this log "
              f"is public).\n")
        print("\n".join(session_finding_lines(sess)))
        print("\nThe PR-opening harness appends a session URL; this repository is")
        print("public. Delete that line on the forge. No push required.")
    if bad or sess:
        print("\nThis check reads EVERY open PR, so a red on a clean PR can come from another PR's")
        print("title or body: once that is fixed, re-run the failed job here too.")
        print("\n".join(rerun_note_lines(edited_trigger_armed())))
        return 1
    print(f"check_pr_descriptions --open [pr-gate {self_id()}]: OK — {len(prs)} open "
          f"PR(s), 0 private-record paths and 0 session trailers/URLs in titles/bodies.")
    if notes:
        print("REF-vs-RUN (which object each verdict is about; never status alone):")
        print("\n".join(notes))
    return 0


# ---------------------------------------------------------------- the self-test's git environment
# git hands a hook GIT_* variables: every commit hook gets GIT_INDEX_FILE (an absolute path under `git commit -a` and in
# a linked worktree), and in a linked worktree GIT_DIR as well; any caller can export either. A `git init`, `add`,
# `commit` or `config` that inherits them acts on THAT repository or index, whatever directory it was pointed at. So the
# self-test runs with every GIT_* variable dropped except the identity ones, and proves the drop on a victim: a scratch
# repository is planted in GIT_DIR and GIT_INDEX_FILE before the drop and must be byte-identical after the body. The
# victim's own build is proven the same way: an OUTER repository, written by hand (no git call, so no guard of its own), is
# planted in GIT_DIR first and must be byte-identical too, so that deleting the build's guard (env=clean) writes it and reds
# the self-test, with no caller of CI's own. GIT_INDEX_FILE is planted beside it only to shadow the caller's index. The
# functions under test are not changed: outside the self-test a caller's GIT_DIR is honoured as before. LIMIT: the
# victim proves the drop for git calls that read `os.environ` while the body runs. An environment copied at import, or
# bound as a default argument, is outside it: a git call handed one acts on the caller's GIT_DIR, the victim stays
# byte-identical, and the self-test can stay green. (This block is the same text in every script that carries it.)
_GIT_IDENTITY = ("GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_AUTHOR_DATE",
                 "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL", "GIT_COMMITTER_DATE")


def _git_free_self_test(body):
    """Run `body()` (a self-test) with no caller GIT_* variable but the identity ones; red if the planted victim changed."""
    import hashlib
    import os
    import shutil
    import subprocess
    import tempfile

    def digest(top):
        h = hashlib.sha256()
        for d, dirs, files in os.walk(top):
            dirs.sort()
            for f in sorted(files):
                p = os.path.join(d, f)
                h.update(os.path.relpath(p, top).replace(os.sep, "/").encode("utf-8", "surrogateescape") + b"\0")
                with open(p, "rb") as fh:
                    h.update(hashlib.sha256(fh.read()).digest())
        return h.hexdigest()

    clean = {k: v for k, v in os.environ.items() if not k.startswith("GIT_") or k in _GIT_IDENTITY}
    saved = {k: v for k, v in os.environ.items() if k.startswith("GIT_")}
    tmp = tempfile.mkdtemp(prefix="selftest-victim-")
    try:
        outer = os.path.join(tmp, "outer")
        os.makedirs(os.path.join(outer, ".git", "objects"))
        os.makedirs(os.path.join(outer, ".git", "refs", "heads"))
        with open(os.path.join(outer, ".git", "HEAD"), "w", encoding="utf-8") as fh:
            fh.write("ref: refs/heads/main\n")
        outer_before = digest(outer)
        os.environ["GIT_DIR"] = os.path.join(outer, ".git")
        os.environ["GIT_INDEX_FILE"] = os.path.join(outer, ".git", "index")
        victim = os.path.join(tmp, "victim")
        os.makedirs(victim)
        with open(os.path.join(victim, "precious.txt"), "w", encoding="utf-8") as fh:
            fh.write("the victim's one file\n")
        # gc.auto / maintenance.auto OFF: a commit otherwise starts `git maintenance run --auto --detach`, whose
        # objects/maintenance.lock can outlive the commit and be read by `before` (a false victim red, 2026-12-04).
        g = ["git", "-C", victim, "-c", "user.name=victim", "-c", "user.email=victim@example.invalid",
             "-c", "commit.gpgsign=false", "-c", "gc.auto=0", "-c", "maintenance.auto=false"]
        for a in (["init", "-q"], ["add", "-A"], ["commit", "-q", "-m", "the victim's only commit"]):
            r = subprocess.run(g + a, env=clean, capture_output=True)
            if r.returncode != 0:
                print("SELF-TEST FAIL: the victim repository could not be built (git " + a[0] + " rc "
                      + str(r.returncode) + "), so the self-test's git environment is unproven")
                return 1
        before = digest(victim)
        os.environ["GIT_DIR"] = os.path.join(victim, ".git")
        os.environ["GIT_INDEX_FILE"] = os.path.join(victim, ".git", "index")
        dropped = [k for k in os.environ if k.startswith("GIT_") and k not in _GIT_IDENTITY]
        for k in dropped:
            del os.environ[k]
        print("self-test git environment: " + str(len(dropped)) + " GIT_* variable(s) dropped, a victim's GIT_DIR and "
              "GIT_INDEX_FILE among them; the victim is compared after the body", flush=True)
        changed = True
        try:
            rc = body()
        finally:
            changed = digest(victim) != before
            wrote_outer = digest(outer) != outer_before
            for k in [k for k in os.environ if k.startswith("GIT_")]:
                del os.environ[k]
            os.environ.update(saved)
            if changed:
                print("SELF-TEST FAIL: the self-test WROTE to the repository GIT_DIR named (the planted victim is not "
                      "byte-identical after the body): a git call of the self-test inherited the caller's GIT_* variables",
                      flush=True)
            if wrote_outer:
                print("SELF-TEST FAIL: the self-test WROTE to the OUTER repository planted before the victim's build "
                      "(not byte-identical after the body): a git call of the victim's build inherited the caller's "
                      "GIT_* variables", flush=True)
        return (rc or 1) if changed or wrote_outer else rc
    finally:
        for k in [k for k in os.environ if k.startswith("GIT_")]:
            del os.environ[k]
        os.environ.update(saved)
        shutil.rmtree(tmp, ignore_errors=True)


def self_test() -> int:
    return _git_free_self_test(_self_test_inner)


def _self_test_inner() -> int:
    failures = []
    S = "se" + "at"
    # ARM 1 — a planted forge-side path must be caught, in TITLE and in BODY.
    if not scan_description(1, "cite " + S + "/x/y.md", ""):
        failures.append("a planted path in a TITLE must be caught")
    if not scan_description(1, "", "see " + S + "/x/y.md line 3"):
        failures.append("a planted path in a BODY must be caught")
    # ...and the finding's identity must NAME the PR and the surface.
    got = scan_description(7, "", "see " + S + "/x/y.md")
    if not got or "PR #7 BODY" not in got[0][0]:
        failures.append("a finding must name its PR number and surface")
    # ARM 2 — compliant prose passes; None body (forge returns null) is safe.
    if scan_description(2, "role wording: the helm's brief", None):
        failures.append("role wording must pass; a null body must not crash")
    # ARM 3 — ref_vs_run, every branch, both directions.
    h = "a" * 40
    if "NO RUN" not in ref_vs_run(h, None, False, 0):
        failures.append("no run on head must say NO RUN")
    if "MISMATCH" not in ref_vs_run(h, "b" * 40, True, 0):
        failures.append("a run on another sha must say MISMATCH")
    if "STALE" not in ref_vs_run(h, h, True, 3):
        failures.append("green + moved base must say GREEN BUT STALE")
    if "NOT green" not in ref_vs_run(h, h, False, 0):
        failures.append("a red run on the current head must say so")
    if "current" not in ref_vs_run(h, h, True, 0):
        failures.append("green on current head over an unmoved base is current")
    # ARM 4 — the vocabulary is the SIBLING'S, not a copy: a shape the sibling
    # catches must be caught HERE through the import, so a sibling repair
    # propagates instead of invalidating this file silently.
    if not any("rootless" in w for _, w, _ in
               scan_description(3, "", "in " + "bri" + "efs" + "/x.md")):
        failures.append("the sibling's newest shape must reach this arm via the import")
    # ARM 5 — a chat-session URL or trailer in forge-side prose is
    # caught in TITLE and BODY, the finding names its PR and surface, the matched
    # text is never echoed, and the attribution the scrub KEPT still passes.
    # Assembled from parts so this file's own source never matches the shapes.
    url = "https://" + "claude" + ".ai" + "/code/" + "session_" + "PLANTED0000"
    key = "Claude" + "-Session"
    if not scan_session(5, "", "Summary\n\n" + url + "\n"):
        failures.append("a planted session URL in a BODY must be caught")
    if not scan_session(5, "see " + url, ""):
        failures.append("a planted session URL in a TITLE must be caught")
    if not scan_session(5, "", "Summary\n\n" + key + ": abc\n"):
        failures.append("a planted session trailer in a BODY must be caught")
    got = scan_session(8, "", "x\n" + url)
    if not got or "PR #8 BODY" not in got[0][0]:
        failures.append("a session finding must name its PR number and surface")
    if any("PLANTED0000" in l for l in session_finding_lines(got)):
        failures.append("a session finding must NEVER echo the matched text")
    kept = ("Co-Authored-By: Claude <noreply@anthropic.com>\n\nGenerated with "
            "[Claude Code](https://" + "claude" + ".com/claude-code)")
    if scan_session(6, "", kept) or scan_session(6, None, None):
        failures.append("Co-Authored-By, the product link and a null body must pass")
    # ...and open_mode ITSELF, through a fake forge: a scanner nobody calls, or a
    # finding printed over rc 0, passes every check above.
    real_gh = globals()["_gh"]

    def drive(*prs, runs=True):
        def fake_gh(args):
            if "/pulls?" in args[0]:
                return [{"number": 21 + i, "title": t, "body": b, "head": {"sha": h, "ref": "x"},
                         "base": {"ref": "main"}} for i, (t, b) in enumerate(prs)
                        if "state=open&per_page=100" in args[0]]
            if not runs:
                raise RuntimeError("planted: the check-runs cannot be read")
            return {"check_runs": []} if "/check-runs" in args[0] else {"ahead_by": 0}
        buf = io.StringIO()
        globals()["_gh"], argv, sys.argv = fake_gh, sys.argv, ["x", "--open", "--repo", "owner/repo"]
        try:   # through main(): a dispatch that never scans reads as clean
            with contextlib.redirect_stdout(buf):
                rc = main()
        finally:
            globals()["_gh"], sys.argv = real_gh, argv
        return rc, buf.getvalue()
    trailer = "a " + key + " trailer"
    for what, title, body, surface, shape in (
            ("a session URL in a BODY", "t", "Summary\n\n" + url + "\n", "BODY", "session URL"),
            ("a session URL in a TITLE", "see " + url, None, "TITLE", "session URL"),
            ("a session trailer in a BODY", "t", key + ": PLANTED0000\n", "BODY", trailer)):
        rc, out = drive((title, body))
        if rc != 1 or f"PR #21 {surface}: " not in out or shape not in out:
            failures.append(f"open_mode must RED on {what}, naming the PR, the surface and the shape")
        if "PLANTED0000" in out:
            failures.append(f"open_mode must NEVER echo the matched text ({what})")
    both = "see " + S + "/x/y.md and " + url   # on ONE line: the path finding's own line carries the URL
    for surface, pr in (("BODY", ("t", both)), ("TITLE", (both, None))):
        rc, out = drive(pr)
        if rc != 1 or "private-record path(s)" not in out or "chat-session" not in out:
            failures.append(f"a {surface} with BOTH a private path and a session URL must report both")
        if "PLANTED0000" in out or "/x/y" in out:
            failures.append(f"a {surface} with both on ONE line must echo NEITHER: the path finding withholds its line too")
    # TWO open PRs that each carry one kind of finding, for each kind: both are counted and both are NAMED. Reading one
    # PR alone, or keeping one PR's finding alone, loses a name. Again with the check-runs unreadable: a finding does not
    # wait for the REF-vs-RUN line. One FAIL only, so no other kind's line can stand in for the name.
    for what, text, head in (("a private path", "see " + S + "/x/y.md", "private-record path(s)"),
                             ("a session URL", url, "chat-session")):
        # ONE clean PR beside one dirty, in both orders: a clean PR neither ends the scan nor clears what was found
        for n, prs in ((21, (("t", text), ("t", kept))), (22, (("t", kept), ("t", text)))):
            rc, out = drive(*prs)
            if rc != 1 or f"PR #{n} BODY" not in out or f": 1 {head}" not in out:
                failures.append(f"of two open PRs, the one that carries {what}, #{n}, must be found (got rc {rc})")
        for runs in (True, False):
            rc, out = drive(("t", text), ("t", text), runs=runs)
            lost = [n for n in (21, 22) if f"PR #{n} BODY" not in out]
            if rc != 1 or lost or f": 2 {head}" not in out or out.count("FAIL [pr-gate") != 1:
                failures.append(f"two open PRs that each carry {what}, check-runs {'read' if runs else 'UNREADABLE'}: "
                                f"rc 1, both counted and both named (got rc {rc}, not named: {lost})")
            if "EVERY open PR" not in out:
                failures.append("a red must say it can come from another PR's text")
    rc, out = drive(("t", "see " + S + "/x/y.md"))
    if rc != 1 or "chat-session" in out:
        failures.append("open_mode must RED on a private path alone, and name no session finding")
    if "fires a fresh Scrub run by itself" not in out:
        failures.append("a red must say what re-runs this check after the edit, read from this workflow's trigger")
    rc, out = drive(("t", kept))
    if rc != 0 or "0 session trailers/URLs" not in out:
        failures.append("open_mode must stay GREEN on the kept attribution and say what it read")
    # ARM 6 (jyh/salt) -- the remedy promises a re-run on edit ONLY where the
    # workflow's bytes say so. Every state planted, both list forms; the note
    # must not promise what an unarmed trigger cannot deliver; and THIS
    # repository's own workflow must be armed, so dropping `edited` reds here.
    d = tempfile.mkdtemp(prefix="pr-gate-selftest-wf-")
    try:
        def wf(text):
            p = os.path.join(d, "w.yml")
            with open(p, "w", encoding="utf-8") as fh:
                fh.write(text)
            return p
        top = "on:\n  push:\n  pull_request:\n"
        if edited_trigger_armed(wf(top + "    types: [opened, synchronize, "
                                   "reopened, edited]\n\njobs:\n")) is not True:
            failures.append("an inline types list naming `edited` must read armed")
        if edited_trigger_armed(wf(top + "    # a comment\n    types:\n      - opened"
                                   "\n      - edited\n\njobs:\n")) is not True:
            failures.append("a block types list naming `edited` must read armed")
        if edited_trigger_armed(wf(top + "\npermissions:\n")) is not False:
            failures.append("a bare pull_request trigger (default types) is NOT armed")
        if edited_trigger_armed(wf(top + "    types: [opened, synchronize]\n")) is not False:
            failures.append("a types list without `edited` is NOT armed")
        if edited_trigger_armed(wf(top + "    types:\n      - opened\n  workflow_dispatch:\n"
                                   )) is not False:
            failures.append("a block list that ends without `edited` is NOT armed")
        # The non-author read's two findings, each planted with its control.
        # (1) A COMMENT IS NOT CONFIGURATION: `edited` in a trailing comment must
        # not read armed -- a false ARMED promises a re-run the trigger cannot give.
        if edited_trigger_armed(wf(top + "    types: [opened, synchronize]  "
                                   "# edited is deliberately NOT listed\n")) is not False:
            failures.append("`edited` inside a trailing COMMENT must NOT read armed")
        if edited_trigger_armed(wf(top + "    types:\n      - opened  # not edited\n"
                                   "      - edited  # re-run on a body edit\n")) is not True:
            failures.append("a block item with a trailing comment must still be read")
        if edited_trigger_armed(wf("on:\n  push:\n  pull_request:  # why\n    types: "
                                   "[edited]\n")) is not True:
            failures.append("a trigger line with a trailing comment must still be found")
        # (2) THE SET, NOT THE MEMBER: `types:` REPLACES the Actions defaults, so
        # `types: [edited]` is armed for the REMEDY while the gate stops running
        # on opened/synchronize. The set is readable, and the defaults are named.
        if pull_request_types(wf(top + "    types: [edited]\n")) != frozenset({"edited"}):
            failures.append("pull_request_types must return the SET it read")
        if pull_request_types(wf(top + "\npermissions:\n")) != _DEFAULT_TYPES:
            failures.append("a bare pull_request trigger means the Actions DEFAULT types")
        if _REQUIRED_TYPES <= pull_request_types(wf(top + "    types: [edited]\n")):
            failures.append("`types: [edited]` must FAIL the required-set test: the "
                            "gate would stop running on opened and synchronize")
        if edited_trigger_armed(wf("on:\n  push:\n")) is not None:
            failures.append("no pull_request trigger at all is UNREADABLE, not unarmed")
        if edited_trigger_armed(os.path.join(d, "absent.yml")) is not None:
            failures.append("a missing workflow is UNREADABLE, not unarmed")
    finally:
        shutil.rmtree(d, ignore_errors=True)
    yes, no, unk = (" ".join(rerun_note_lines(x)) for x in (True, False, None))
    if "by itself" not in yes or "gh run rerun" not in yes:
        failures.append("the armed note must promise the re-run AND name the fallback")
    for label, text in (("unarmed", no), ("unreadable", unk)):
        if "by itself" in text or "gh run rerun" not in text or "NO run" not in text:
            failures.append(f"the {label} note must NOT promise a re-run, and must "
                            "say to re-run the failed job by hand")
    here = pull_request_types()
    if here is None or not _REQUIRED_TYPES <= here:
        read = "unreadable" if here is None else (
            "not listed" if "edited" not in here else
            "missing " + ", ".join(sorted(_REQUIRED_TYPES - here)))
        failures.append("THIS repository's .github/workflows/scrub.yml must list "
                        "ALL of opened, synchronize, reopened and `edited` in its "
                        f"pull_request types (read: {read}) -- `types:` REPLACES the "
                        "defaults, and the remedy this gate prints depends on `edited`")
    # ...and that list is worth nothing if the job is filtered, made conditional, or no longer scans. Each way of unwiring
    # is planted in this repository's own workflow, and then the workflow itself is read.
    step = r"(?m)^( +)(run: python3? scripts/check_pr_descriptions\.py --open)$"

    def unwired(text):
        lines = [_no_comment(l).rstrip() for l in text.splitlines()]
        on = lines[lines.index("  pull_request:") + 1:] if "  pull_request:" in lines else []
        on = on[:next((i for i, l in enumerate(on) if l and not l.startswith("    ")), len(on))]
        jobs = re.split(r"\n(?=  [\w-]+:\n)", "\n".join(lines).partition("\njobs:\n")[2])
        runs = [j for j in jobs if re.search(step, j)]
        return ([f"`{l.strip()}` filters its pull_request trigger" for l in on
                 if re.match(r"    [\w-]+:", l) and not l.startswith("    types:")]
                + ([] if runs else ["no job runs `check_pr_descriptions.py --open`"])
                + ["the job that runs --open, or a step in it, is conditional" for j in runs
                   if re.search(r"(?m)^ +(- )?(if|continue-on-error):", j)])
    try:
        text = pathlib.Path(_WORKFLOW).read_text(encoding="utf-8")
    except OSError:
        text = ""                                   # named above as unreadable
    for what, planted in (("a filter beside the types", text.replace("  pull_request:\n", "  pull_request:\n    branches: [release]\n", 1)),
                          ("a condition", re.sub(step, r"\1if: github.event_name == 'push'\n\1\2", text)),
                          ("the --open step commented out", re.sub(step, r"\1# \2", text)),
                          ("the --open step replaced", re.sub(step, r"\1run: true", text))):
        if not unwired(planted):
            failures.append(f"a workflow with {what} must read as unwired")
    failures += [f"THIS repository's scrub.yml does not read PR prose: {why}" for why in unwired(text)]
    for f in failures:
        print(f"SELF-TEST FAIL: {f}")
    if failures:
        return 1
    print(f"check_pr_descriptions SELF-TEST [pr-gate {self_id()}] over "
          f"[gate {gate.self_id()}]: OK (title+body arms both directions; "
          f"session arm both surfaces, never echoed, open_mode driven through a fake forge; "
          f"ref_vs_run all five branches; sibling vocabulary reached via import; "
          f"pull_request types read from the workflow's bytes as a SET, comments "
          f"dropped, thirteen planted states)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="forge-side prose gate (row I(a))")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--open", action="store_true",
                    help="scan every open PR's title+body via the forge API")
    ap.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", ""),
                    help="owner/name; defaults to GITHUB_REPOSITORY")
    args = ap.parse_args()
    if args.self_test:
        return self_test()
    if args.open:
        if not args.repo:
            print("FAIL: no repo — pass --repo owner/name or set GITHUB_REPOSITORY")
            return 1
        return open_mode(args.repo)
    ap.print_help()
    return 2


if __name__ == "__main__":
    sys.exit(main())
