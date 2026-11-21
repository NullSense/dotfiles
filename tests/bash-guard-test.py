#!/usr/bin/env python3
"""Regression table for the bash-guard PreToolUse hook (search hygiene and polling loops)."""
import sys
sys.dont_write_bytecode = True
import importlib.machinery
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HOOK = ROOT / "home/.claude/hooks/bash-guard.py"
loader = importlib.machinery.SourceFileLoader("bash_guard", str(HOOK))
spec = importlib.util.spec_from_loader(loader.name, loader)
guard = importlib.util.module_from_spec(spec)
loader.exec_module(guard)

CWD = "/home/nullsense/Programming/sift"
PASS, DENY = "pass", "deny"

# (command, expected, needle): needle is the rewritten command, or a substring of the denial.
CASES = [
    # Recursive grep and find searches: use rg.
    ("grep -r foo src", DENY, "Use `rg`"),
    ("grep -rn foo .", DENY, "Use `rg`"),
    ("grep -Rli foo lib", DENY, "Use `rg`"),
    ("grep --recursive foo", DENY, "Use `rg`"),
    ("grep -d recurse foo .", DENY, "Use `rg`"),
    ("cd src && grep -r foo .", DENY, "Use `rg`"),
    ("find . -name '*.rs'", DENY, "Use `rg`"),
    ("find src -type f -iname 'x*' | head", DENY, "Use `rg`"),
    ("find . -type f -exec grep -l foo {} +", DENY, "Use `rg`"),
    ("x=$(find . -path '*/target' -prune)", DENY, "Use `rg`"),
    ("bash -c 'grep -r foo .'", DENY, "Use `rg`"),
    # Time limit: rewrite the head of a top-level pipeline, deny anything else.
    ("rg foo", PASS, "timeout 10 rg foo"),
    ("rg -n foo src | head -20", PASS, "timeout 10 rg -n foo src | head -20"),
    ("cd src && rg foo", PASS, "cd src && timeout 10 rg foo"),
    ("fd Cargo.toml", PASS, "timeout 10 fd Cargo.toml"),
    ("rg --files -g '*.md' docs", PASS, "timeout 10 rg --files -g '*.md' docs"),
    ("find . -maxdepth 1 -mtime -1", PASS, "timeout 10 find . -maxdepth 1 -mtime -1"),
    ("nice rg foo", PASS, "timeout 10 nice rg foo"),
    ("timeout 30 rg foo", DENY, "wrap the search in `timeout 10`"),
    ("RUST_LOG=x rg foo", DENY, "wrap the search in `timeout 10`"),
    ("git ls-files | rg foo src", DENY, "wrap the search in `timeout 10`"),
    ("vim $(rg -l foo)", DENY, "wrap the search in `timeout 10`"),
    ("bash -c 'rg foo'", DENY, "wrap the search in `timeout 10`"),
    ("rg foo; rg bar", PASS, "timeout 10 rg foo; timeout 10 rg bar"),
    # Broad roots.
    ("timeout 10 rg foo ~", DENY, "rooted at ~"),
    ("timeout 10 rg foo $HOME", DENY, "rooted at $HOME"),
    ("timeout 10 fd x /", DENY, "rooted at /"),
    ("timeout 10 rg foo /home/nullsense/", DENY, "rooted at /home/nullsense/"),
    ("timeout 10 find / -mtime -1", DENY, "rooted at /"),
    ("rg foo ~/Programming/sift/docs", PASS, "timeout 10 rg foo ~/Programming/sift/docs"),
    # Polling loops.
    ("until grep -q done log; do sleep 5; done", DENY, "polling loops"),
    ("while true; do sleep 1; done", DENY, "polling loops"),
    ("while pgrep -f cargo >/dev/null; do :; done", DENY, "pgrep -f"),
    ("while :\ndo\n  sleep 2\ndone", DENY, "polling loops"),
    ("bash -c 'while true; do sleep 1; done'", DENY, "polling loops"),
    # False-positive controls: pass through untouched.
    ("cargo test -p x -- --grep foo", PASS, None),
    ("cargo nextest run -E 'test(grep)'", PASS, None),
    ("git grep -n foo", PASS, None),
    ("git grep -r foo", PASS, None),
    ("timeout 5 rg foo", PASS, None),
    ("timeout 10s fd x | head", PASS, None),
    ("timeout -k 2 8 find . -mtime -1", PASS, None),
    ("echo \"while sleep\"", PASS, None),
    ("echo 'grep -r x /'", PASS, None),
    ("echo while; echo sleep", PASS, None),
    ("git log | rg foo", PASS, None),
    ("git log | grep -c fix", PASS, None),
    ("grep -n foo src/main.rs", PASS, None),
    ("moon run sift:lint --concurrency 2", PASS, None),
    ("./scripts/check.sh  # runs grep -r internally", PASS, None),
    ("for f in a b; do echo $f; sleep 1; done", PASS, None),
    ("while read -r line; do echo \"$line\"; done < list", PASS, None),
    ("python3 - <<'EOF'\nwhile True:\n    time.sleep(1)\nimport subprocess; subprocess.run(['grep','-r','x','/'])\nEOF",
     PASS, None),
    ("cat <<EOF > f\nrg foo ~\nEOF\necho ok", PASS, None),
    ("rg --version", PASS, None),
    ("ls -la", PASS, None),
    # Escape hatch.
    ("while true; do sleep 1; done  # bash-guard: allow watching a flaky device", PASS, None),
    ("grep -r foo / # bash-guard: allow audit of system config", PASS, None),
]


def run(command, cwd=CWD):
    return guard.decide({"tool_name": "Bash", "tool_input": {"command": command,
                                                             "description": "d"}, "cwd": cwd})


def check(command, expected, needle):
    out = run(command)
    spec = (out or {}).get("hookSpecificOutput", {})
    if expected == DENY:
        assert spec.get("permissionDecision") == "deny", (command, out)
        assert needle in spec["permissionDecisionReason"], (command, spec)
        return
    assert spec.get("permissionDecision") != "deny", (command, out)
    if needle is None:
        assert out is None, (command, out)
    else:
        assert "permissionDecision" not in spec, (command, spec)
        assert spec["updatedInput"] == {"command": needle, "description": "d"}, (command, spec)


with tempfile.TemporaryDirectory(dir=os.environ.get("TMPDIR")) as scratch:
    guard.STATE = os.path.join(scratch, "state")
    for case in CASES:
        check(*case)
    log = [json.loads(line) for line in open(os.path.join(guard.STATE, "allow.log"))]
    assert [entry["reason"] for entry in log] == ["watching a flaky device",
                                                  "audit of system config"], log
    print(f"PASS: {len(CASES)} bash-guard table cases (denials, timeout rewrites, broad roots, "
          "polling loops, false-positive controls, logged escape hatch)")

    # The cwd counts as the root of a path-less search.
    assert "rooted at" in run("timeout 5 rg foo", cwd="/home/nullsense")["hookSpecificOutput"][
        "permissionDecisionReason"]
    assert "rooted at" in run("timeout 5 find . -mtime -1", cwd="/")["hookSpecificOutput"][
        "permissionDecisionReason"]
    assert run("timeout 5 rg foo", cwd=CWD) is None
    assert run("git status", cwd="/home/nullsense") is None
    print("PASS: path-less searches from / or the home directory denied; elsewhere allowed")

    # Other tools and malformed input pass through; a guard bug fails open.
    assert guard.decide({"tool_name": "Read", "tool_input": {"command": "grep -r x"}}) is None
    assert guard.decide({"tool_name": "Bash", "tool_input": {}}) is None

    # End to end, with --chain: a fake next hook prefixes a wrapper like repowise-rewrite.
    fake = Path(scratch) / "fake-rewrite"
    fake.write_text("#!/usr/bin/env python3\nimport json,shlex,sys\n"
                    "p=json.load(sys.stdin); c=p['tool_input']['command']\n"
                    "if c.startswith('deny-me'): print(json.dumps({'hookSpecificOutput':"
                    "{'hookEventName':'PreToolUse','permissionDecision':'deny',"
                    "'permissionDecisionReason':'no'}})); sys.exit()\n"
                    "w = shlex.quote(c) if '|' in c else c\n"
                    "print(json.dumps({'hookSpecificOutput':{'hookEventName':'PreToolUse',"
                    "'permissionDecision':'allow','updatedInput':{'command':'wrap '+w}}}))\n")
    fake.chmod(0o700)

    def hook(command, *extra):
        payload = json.dumps({"tool_name": "Bash", "tool_input": {"command": command}, "cwd": CWD})
        res = subprocess.run([sys.executable, str(HOOK), *extra], input=payload.encode(),
                             capture_output=True, timeout=10)
        assert res.returncode == 0, res
        return json.loads(res.stdout)["hookSpecificOutput"] if res.stdout else None

    chained = ("--chain", str(fake))
    assert hook("git status", *chained)["updatedInput"]["command"] == "wrap git status"
    combo = hook("rg foo", *chained)
    assert combo["updatedInput"]["command"] == "wrap timeout 10 rg foo", combo
    assert combo["permissionDecision"] == "allow", combo
    assert hook("rg foo | head", *chained)["updatedInput"]["command"] == \
        "wrap 'timeout 10 rg foo | head'"
    assert hook("grep -r x .", *chained)["permissionDecision"] == "deny"
    assert hook("echo hi # bash-guard: allow test", *chained)["updatedInput"]["command"] == \
        "wrap echo hi # bash-guard: allow test"
    assert hook("rg foo")["updatedInput"]["command"] == "timeout 10 rg foo"
    assert hook("git status") is None
    garbage = subprocess.run([sys.executable, str(HOOK)], input=b"not json", capture_output=True)
    assert garbage.returncode == 0 and garbage.stdout == b"", garbage
    print("PASS: --chain hands untouched calls to the next hook, composes its prefix rewrite "
          "with the timeout, keeps its denials, and malformed input fails open")
