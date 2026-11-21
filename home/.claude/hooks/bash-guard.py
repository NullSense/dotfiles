#!/usr/bin/python3 -S
"""bash-guard: Claude Code PreToolUse hook for the agent's own Bash command text.

Denies recursive grep and find name/content searches (use rg), searches rooted at / or the home
directory, and shell polling loops (until/while with sleep, pgrep -f in a loop). rg/fd/find must
run under `timeout N` (N <= 10): a search at the head of a top-level pipeline is rewritten with a
`timeout 10` prefix through updatedInput; any other placement is denied. Builds, git, cargo, moon
and scripts are never inspected: only the words of the command the agent typed, plus the bodies of
its own `bash -c '...'` strings and `$(...)` substitutions.

Escape hatch: a command containing `# bash-guard: allow <reason>` passes and is logged to
~/.local/state/bash-guard/allow.log.

Claude Code runs matching hooks in parallel and does not document which `updatedInput` wins, so
this hook is the only Bash rewriter: `--chain CMD` hands every call it neither denies nor rewrites
to CMD (the repowise-rewrite hook) with the same stdin. Any internal error fails open.
"""
import json
import os
import re
import sys
import time

STATE = os.path.join(os.path.expanduser("~"), ".local/state/bash-guard")
ALLOW = re.compile(r"#\s*bash-guard:\s*allow\b[ \t]*([^\n]*)")
TIMEOUT_MAX = 10.0
OPS = ("&&", "||", ";;", "|&", "&>>", "&>", ">>", ">&", "<&", "<<<", "<<-", "<<", "<>", ">|",
       ";", "|", "&", "(", ")", "<", ">")
OP_CHARS = set(";&|()<>")
SEPARATORS = {";", "&", "&&", "||", "|", "|&", "\n", "(", ")", ";;"}
RESERVED_PREFIX = {"if", "then", "else", "elif", "do", "!", "{", "}", "time", "fi", "esac"}
SHELLS = {"bash", "sh", "zsh", "dash"}
SEARCHERS = {"rg", "fd", "fdfind", "find"}
HOME = os.path.expanduser("~")
BROAD_ROOTS = {"/", "~", "$HOME", "${HOME}", HOME, "/home"}

MSG_GREP = ("bash-guard: recursive grep / find name or content searches are denied. Use `rg` "
            "(respects .gitignore) for content and `rg --files -g '<glob>'` (or `fd`) for names, "
            "wrapped in `timeout 10`.")
MSG_TIMEOUT = ("bash-guard: wrap the search in `timeout 10`; if it needs longer, narrow the "
               "path/glob.")
MSG_ROOT = ("bash-guard: a search rooted at {root} walks the whole home or filesystem; name the "
            "narrowest directory that can contain the answer.")
MSG_LOOP = ("bash-guard: shell polling loops are denied ({why}). Use run_in_background (the "
            "harness notifies you on exit), the Monitor tool, `wait $pid`, or `timeout N cmd`.")


class Word:
    __slots__ = ("value", "start", "subs")

    def __init__(self, value, start, subs):
        self.value, self.start, self.subs = value, start, subs


class Op:
    __slots__ = ("value", "start")

    def __init__(self, value, start):
        self.value, self.start = value, start


def skip_subst(s, i):
    """Index just past the `)` closing a `$(` whose body starts at i, quote-aware."""
    depth = 1
    n = len(s)
    while i < n:
        c = s[i]
        if c == "\\":
            i += 2
            continue
        if c == "'":
            j = s.find("'", i + 1)
            i = n if j < 0 else j + 1
            continue
        if c == '"':
            i = skip_dquote(s, i + 1, [])
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return n


def skip_dquote(s, i, subs):
    """Index just past the closing `"`; records `$(...)` bodies found inside."""
    n = len(s)
    while i < n:
        c = s[i]
        if c == "\\":
            i += 2
            continue
        if c == '"':
            return i + 1
        if c == "$" and s.startswith("$(", i) and not s.startswith("$((", i):
            end = skip_subst(s, i + 2)
            subs.append(s[i + 2:end - 1])
            i = end
            continue
        i += 1
    return n


def lex(s):
    """Tokens of a shell command: Words (unquoted value, offset, $() bodies) and Ops. Comments
    and here-document bodies are dropped."""
    tokens, heredocs = [], []
    i, n = 0, len(s)
    while i < n:
        c = s[i]
        if c in " \t":
            i += 1
            continue
        if c == "\\" and s.startswith("\\\n", i):
            i += 2
            continue
        if c == "\n":
            tokens.append(Op("\n", i))
            i += 1
            for strip_tabs, delim in heredocs:
                while i < n:
                    j = s.find("\n", i)
                    line = s[i:] if j < 0 else s[i:j]
                    i = n if j < 0 else j + 1
                    if (line.lstrip("\t") if strip_tabs else line) == delim:
                        break
            heredocs = []
            continue
        if c == "#":
            j = s.find("\n", i)
            i = n if j < 0 else j
            continue
        if c in OP_CHARS:
            op = next(o for o in OPS if s.startswith(o, i))
            tokens.append(Op(op, i))
            i += len(op)
            if op in ("<<", "<<-"):
                while i < n and s[i] in " \t":
                    i += 1
                word, i = read_word(s, i)
                heredocs.append((op == "<<-", word.value))
            continue
        word, i = read_word(s, i)
        tokens.append(word)
    return tokens


def read_word(s, i):
    start, n = i, len(s)
    out, subs = [], []
    while i < n:
        c = s[i]
        if c in " \t\n" or c in OP_CHARS:
            break
        if c == "\\":
            out.append(s[i + 1:i + 2])
            i += 2
        elif c == "'":
            j = s.find("'", i + 1)
            j = n if j < 0 else j
            out.append(s[i + 1:j])
            i = j + 1
        elif c == '"':
            end = skip_dquote(s, i + 1, subs)
            out.append(s[i + 1:end - 1].replace('\\"', '"'))
            i = end
        elif c == "$" and s.startswith("$(", i):
            end = skip_subst(s, i + 2)
            subs.append(s[i + 2:end - 1])
            out.append(s[i:end])
            i = end
        elif c == "`":
            j = s.find("`", i + 1)
            j = n if j < 0 else j
            subs.append(s[i + 1:j])
            out.append(s[i:j + 1])
            i = j + 1
        else:
            out.append(c)
            i += 1
    return Word("".join(out), start, subs), i


ASSIGN = re.compile(r"[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=")


class Command:
    """One simple command: its words after redirections are removed, and its position."""
    __slots__ = ("words", "pipeline_head", "loop", "first_start", "assigns", "subs")

    def __init__(self, pipeline_head, loop):
        self.words, self.pipeline_head, self.loop, self.subs = [], pipeline_head, loop, []
        self.first_start, self.assigns = None, False


def commands(tokens):
    """Split tokens into simple commands, tracking loop nesting and pipeline heads."""
    out = []
    loop = 0
    cmd = Command(True, 0)
    skip_next = False
    for k, tok in enumerate(tokens):
        if isinstance(tok, Op):
            if tok.value in SEPARATORS:
                if cmd.words or cmd.subs:
                    out.append(cmd)
                cmd = Command(tok.value not in ("|", "|&"), loop)
                continue
            skip_next = not tok.value.startswith("<<")  # heredoc delimiter already consumed
            # A file-descriptor number glued to the operator (`2>`) was lexed as a word.
            if cmd.words and re.fullmatch(r"\d+", cmd.words[-1].value) and \
                    cmd.words[-1].start + len(cmd.words[-1].value) == tok.start:
                cmd.words.pop()
            continue
        if skip_next:
            skip_next = False
            continue
        if not cmd.words:
            word = tok.value
            if word in ("while", "until"):
                loop += 1
                cmd.loop = loop
                continue
            if word == "done":
                loop = max(0, loop - 1)
                cmd.loop = loop
                continue
            if word in RESERVED_PREFIX:
                continue
            if ASSIGN.match(word):
                cmd.assigns = True
                cmd.subs.extend(tok.subs)
                continue
            cmd.first_start = tok.start
        cmd.words.append(tok)
        cmd.subs.extend(tok.subs)
    if cmd.words or cmd.subs:
        out.append(cmd)
    return out


def parse_duration(text):
    m = re.fullmatch(r"(\d+(?:\.\d*)?|\.\d+)([smhd]?)", text)
    if not m:
        return None
    return float(m[1]) * {"": 1, "s": 1, "m": 60, "h": 3600, "d": 86400}[m[2]]


def unwrap(values):
    """(program index, timeout seconds or None) after skipping wrappers such as timeout/env/nice."""
    i, limit, n = 0, None, len(values)
    while i < n:
        v = os.path.basename(values[i])
        if v == "timeout":
            i += 1
            while i < n and values[i].startswith("-"):
                flag = values[i]
                i += 1
                if flag in ("-k", "-s", "--kill-after", "--signal"):
                    i += 1
            seconds = parse_duration(values[i]) if i < n else None
            if seconds is not None:
                limit = seconds if limit is None else min(limit, seconds)
            i += 1
        elif v == "env":
            i += 1
            while i < n and (values[i].startswith("-") or "=" in values[i]):
                i += 2 if values[i] in ("-u", "-C", "-S", "--unset", "--chdir") else 1
        elif v in ("nice", "ionice", "chrt", "taskset", "stdbuf"):
            i += 1
            while i < n and values[i].startswith("-"):
                i += 2 if values[i] in ("-n", "-c", "-p") else 1
        elif v in ("nohup", "command", "exec", "setsid", "builtin", "time", "noglob"):
            i += 1
            while i < n and values[i].startswith("-") and v != "nohup":
                i += 1
        elif v == "repowise" and i + 1 < n and values[i + 1] == "distill":
            i += 2
            while i < n and values[i].startswith("--"):
                i += 1 if "=" in values[i] else 2
        else:
            break
    return i, limit


RG_ARG = set("efgtTmABCjMErd") | {
    "--regexp", "--file", "--glob", "--iglob", "--type", "--type-not", "--type-add", "--type-clear",
    "--max-count", "--after-context", "--before-context", "--context", "--threads", "--max-columns",
    "--encoding", "--replace", "--max-depth", "--maxdepth", "--sort", "--sortr", "--color",
    "--colors", "--context-separator", "--field-match-separator", "--field-context-separator",
    "--max-filesize", "--pre", "--pre-glob", "--path-separator", "--engine", "--regex-size-limit",
    "--dfa-size-limit", "--ignore-file", "--hostname-bin", "--hyperlink-format", "--generate",
    "--dfa-size-limit", "--colors"}
FD_ARG = set("eEtdxXScjo") | {
    "--extension", "--exclude", "--type", "--max-depth", "--min-depth", "--exact-depth", "--exec",
    "--exec-batch", "--size", "--changed-within", "--changed-before", "--owner", "--max-results",
    "--threads", "--color", "--format", "--search-path", "--base-directory", "--ignore-file",
    "--path-separator", "--batch-size", "--max-buffer-time", "--and", "--hyperlink"}
GREP_ARG = set("efmABCdD") | {"--regexp", "--file", "--max-count", "--after-context",
                               "--before-context", "--context", "--include", "--exclude",
                               "--exclude-dir", "--exclude-from", "--directories", "--devices",
                               "--label", "--color", "--colour", "--binary-files"}


def positionals(args, takes_arg):
    """(positional args, flags seen) of a getopt-style argument list."""
    pos, flags = [], []
    i, n = 0, len(args)
    while i < n:
        a = args[i]
        i += 1
        if a == "--":
            pos.extend(args[i:])
            break
        if a.startswith("--"):
            name = a.split("=", 1)[0]
            flags.append(name)
            if "=" not in a and name in takes_arg:
                flags.append(args[i] if i < n else "")
                i += 1
            continue
        if a.startswith("-") and len(a) > 1:
            for j, ch in enumerate(a[1:]):
                flags.append("-" + ch)
                if ch in takes_arg:
                    if j == len(a) - 2:
                        flags.append(args[i] if i < n else "")
                        i += 1
                    else:
                        flags.append(a[j + 2:])
                    break
            continue
        pos.append(a)
    return pos, flags


def find_paths(args):
    i = 0
    while i < len(args) and (args[i] in ("-H", "-L", "-P", "-D") or re.fullmatch(r"-O\d", args[i])):
        i += 2 if args[i] == "-D" else 1
    paths = []
    while i < len(args) and not (args[i].startswith("-") or args[i] in ("(", "!", ",", ")")):
        paths.append(args[i])
        i += 1
    return paths, args[i:]


FIND_NAME = {"-name", "-iname", "-path", "-ipath", "-regex", "-iregex", "-wholename",
             "-iwholename", "-lname", "-ilname"}
FIND_ACTION = {"-delete", "-exec", "-execdir", "-ok", "-okdir"}
CONTENT_TOOLS = {"grep", "egrep", "fgrep", "rg", "ag", "ack"}


def broad(paths, cwd):
    """The first path that names /, /home or the home directory itself (relative paths are
    resolved against the hook's cwd), or None."""
    for p in paths:
        norm = p.rstrip("/") or "/"
        if norm in BROAD_ROOTS:
            return p
        if isinstance(cwd, str) and cwd.startswith("/") and not norm.startswith(("/", "~", "$")):
            if os.path.normpath(os.path.join(cwd, norm)) in BROAD_ROOTS:
                return f"{p} (cwd {cwd})"
    return None


class Verdict:
    def __init__(self):
        self.deny = None
        self.inserts = []

    def refuse(self, message):
        if self.deny is None:
            self.deny = message


def inspect(text, verdict, nested, inherited, cwd, depth=0):
    if depth > 4:
        return
    for cmd in commands(lex(text)):
        values = [w.value for w in cmd.words]
        for sub in cmd.subs:
            inspect(sub, verdict, True, inherited, cwd, depth + 1)
        idx, limit = unwrap(values)
        if idx >= len(values):
            continue
        prog = os.path.basename(values[idx])
        args = values[idx + 1:]
        if inherited is not None:
            limit = inherited if limit is None else min(limit, inherited)
        if cmd.loop:
            if prog == "sleep":
                verdict.refuse(MSG_LOOP.format(why="`sleep` inside an until/while loop"))
            elif prog == "pgrep" and any(a == "-f" or re.fullmatch(r"-[a-z]*f[a-z]*", a)
                                         for a in args):
                verdict.refuse(MSG_LOOP.format(
                    why="`pgrep -f` in a loop matches its own shell command line"))
        if prog in SHELLS and "-c" in args[:3]:
            body_index = args.index("-c") + 1
            if body_index < len(args):
                inspect(args[body_index], verdict, True, limit, cwd, depth + 1)
            continue
        if prog in ("grep", "egrep", "fgrep"):
            pos, flags = positionals(args, GREP_ARG)
            if any(f in ("-r", "-R", "--recursive", "--dereference-recursive") for f in flags) \
                    or any(a in ("--directories=recurse", "-drecurse") for a in args) \
                    or any(f in ("-d", "--directories") and flags[k + 1:k + 2] == ["recurse"]
                           for k, f in enumerate(flags)):
                verdict.refuse(MSG_GREP)
            continue
        if prog not in SEARCHERS:
            continue
        if prog == "find":
            paths, expr = find_paths(args)
            exec_tools = {os.path.basename(expr[k + 1]) for k, e in enumerate(expr[:-1])
                          if e in FIND_ACTION and e != "-delete"}
            if exec_tools & CONTENT_TOOLS or (FIND_NAME & set(expr)
                                             and not (FIND_ACTION & set(expr))):
                verdict.refuse(MSG_GREP)
                continue
            searches = True
        elif prog == "rg":
            pos, flags = positionals(args, RG_ARG)
            patterned = not ({"-e", "-f", "--regexp", "--file", "--files", "--type-list"}
                             & set(flags))
            paths = pos[1:] if patterned else pos
            if {"--help", "-h", "--version", "-V", "--type-list"} & set(flags):
                continue
            searches = bool(paths) or cmd.pipeline_head
        else:
            pos, flags = positionals(args, FD_ARG)
            if {"--help", "-h", "--version", "-V"} & set(flags):
                continue
            paths = pos[1:] + [flags[k + 1] for k, f in enumerate(flags[:-1])
                               if f in ("--search-path", "--base-directory")]
            searches = True
        root = broad(paths or ["."] if searches else paths, cwd)
        if root:
            verdict.refuse(MSG_ROOT.format(root=root))
            continue
        if not searches or (limit is not None and limit <= TIMEOUT_MAX):
            continue
        if limit is not None or nested or cmd.assigns or not cmd.pipeline_head \
                or cmd.first_start is None:
            verdict.refuse(MSG_TIMEOUT)
            continue
        verdict.inserts.append(cmd.first_start)


def log_allow(payload, command, reason):
    try:
        os.makedirs(STATE, mode=0o700, exist_ok=True)
        path = os.path.join(STATE, "allow.log")
        try:
            if os.stat(path).st_size > 256 * 1024:
                os.replace(path, path + ".1")
        except FileNotFoundError:
            pass
        with open(path, "a") as log:
            log.write(json.dumps({"time": time.strftime("%Y-%m-%dT%H:%M:%S"),
                                  "session": payload.get("session_id"), "cwd": payload.get("cwd"),
                                  "reason": reason.strip(), "command": command[:2000]}) + "\n")
    except OSError:
        pass


def decide(payload):
    """The hook's JSON output for one payload, or None to pass the call through unchanged."""
    if payload.get("tool_name") != "Bash":
        return None
    tool_input = payload.get("tool_input") or {}
    command = tool_input.get("command")
    if not isinstance(command, str) or not command.strip():
        return None
    allow = ALLOW.search(command)
    if allow:
        log_allow(payload, command, allow[1])
        return None
    verdict = Verdict()
    inspect(command, verdict, False, None, payload.get("cwd"))
    if verdict.deny:
        return {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                       "permissionDecisionReason": verdict.deny}}
    if not verdict.inserts:
        return None
    rewritten = command
    for at in sorted(verdict.inserts, reverse=True):
        rewritten = rewritten[:at] + "timeout 10 " + rewritten[at:]
    # No permissionDecision: the rewritten command still goes through the normal permission rules.
    return {"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "updatedInput": {**tool_input, "command": rewritten},
        "additionalContext": "bash-guard prefixed the search with `timeout 10`; narrow the "
                             "path/glob if it times out."}}


def chain(target, data):
    """Hand the untouched call to the next hook (`--chain CMD [ARGS]`) with the same stdin."""
    if not target:
        return
    sys.stdout.flush()
    if len(data) < 60000:
        read, write = os.pipe()
        os.write(write, data)
        os.close(write)
        os.dup2(read, 0)
        os.execv(target[0], target)
    import subprocess
    result = subprocess.run(target, input=data, stdout=subprocess.PIPE)
    sys.stdout.buffer.write(result.stdout)


def chain_target(argv):
    if "--chain" not in argv:
        return None
    target = argv[argv.index("--chain") + 1:]
    if target and "/" not in target[0]:
        found = [os.path.join(d, target[0]) for d in os.environ.get("PATH", "").split(":") if d]
        target[0] = next((f for f in found if os.access(f, os.X_OK)), target[0])
    return target if target and os.access(target[0], os.X_OK) else None


def compose(out, payload, data, target):
    """Apply the chained hook's own rewrite of the ORIGINAL command on top of ours, when it is a
    plain prefix (`repowise distill ... CMD` or `... 'CMD'`). Its deny wins; anything else keeps
    our rewrite alone."""
    import shlex
    import subprocess
    try:
        result = subprocess.run(target, input=data, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, timeout=4)
        theirs = (json.loads(result.stdout or b"{}").get("hookSpecificOutput") or {})
    except (OSError, ValueError, subprocess.SubprocessError, AttributeError):
        return out
    if theirs.get("permissionDecision") == "deny":
        return {"hookSpecificOutput": theirs}
    original = payload["tool_input"]["command"]
    ours = out["hookSpecificOutput"]["updatedInput"]["command"]
    wrapped = ((theirs.get("updatedInput") or {}).get("command"))
    if not isinstance(wrapped, str):
        return out
    for before, after in ((original, ours), (shlex.quote(original), shlex.quote(ours))):
        if wrapped.endswith(before) and len(wrapped) > len(before):
            spec = out["hookSpecificOutput"]
            spec["updatedInput"]["command"] = wrapped[:-len(before)] + after
            # The chained hook already approved its wrapper for this call; the timeout prefix
            # narrows the command, it never widens it.
            for key in ("permissionDecision", "permissionDecisionReason"):
                if key in theirs:
                    spec[key] = theirs[key]
            return out
    return out


def main(argv):
    data = sys.stdin.buffer.read()
    target = chain_target(argv)
    try:
        payload = json.loads(data or b"{}")
        out = decide(payload)
        if out is not None and target and "updatedInput" in out["hookSpecificOutput"]:
            out = compose(out, payload, data, target)
    except Exception:  # A guard bug must never block the agent.
        out = None
    if out is not None:
        sys.stdout.write(json.dumps(out))
        return
    chain(target, data)


if __name__ == "__main__":
    main(sys.argv[1:])
