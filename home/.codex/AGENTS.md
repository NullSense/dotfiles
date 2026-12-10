# Agent Instructions (Global)

One global instruction file for every coding agent: `~/.dotfiles/home/.codex/AGENTS.md`. Claude
Code loads it as the user rule `~/.claude/rules/AGENTS.md`, Codex as `~/.codex/AGENTS.md`, omp as
`~/.omp/agent/AGENTS.md`, and OpenCode as `~/.config/opencode/AGENTS.md` (all symlinks). Do not
add a global `CLAUDE.md` or a `~/.claude/AGENTS.md`.

## Dotfiles = plain Git + direct symlinks · repo: `~/.dotfiles/` · public NullSense/dotfiles
Tracked home files live under `~/.dotfiles/home/` using their literal paths. Each live target is an
individual symlink into that tree, so editing `~/.zshrc` or `~/.config/foo` directly edits the
Git-tracked file. There is no render/apply/re-add layer and no encoded filename vocabulary.

**Canonical workflow:** edit the live home path, inspect `git -C ~/.dotfiles diff`, then commit and
push deliberately. `~/.dotfiles/install.sh --check` verifies every tracked target; `--install`
repairs links and preserves conflicting files under `~/.local/state/dotfiles-backups/`.

- Never put plaintext credentials in this public repository. Use Infisical, Agent Vault, systemd
  encrypted credentials, or ignored local state.
- Custom MCP inventory lives in `~/.config/litellm/config-mcp.yaml`; clients connect only to the
  loopback LiteLLM MCP gateway at `http://127.0.0.1:4001/mcp/`.
- New dotfiles go under the literal `home/` path, then run `~/.dotfiles/install.sh --install`.
- Repository-only documentation and bootstrap tools stay outside `home/` and are not linked.

## Delegation
- The lead agent plans at high reasoning effort and gives each sub-agent a concrete plan,
  owned files, acceptance criteria, and a narrow validation budget before dispatch.
- Use medium reasoning effort for delegated implementation work, low (or Haiku) for mechanical
  edits and probes, high for reviews; Fable only for cross-crate design or very large reviews.
  Set the effort explicitly on every dispatch (a thread keeps the effort it was launched with;
  measured 2026-12-10: 64 of 78 implementation lanes ran at high because the lead asked for it).
  The lead agent orchestrates, reviews results, and owns integration; keep expensive validation
  coordinated across agents.
- Context is the token cost: every turn re-reads the whole conversation (measured 2026-12-10:
  ~99% of spend was cache reads at ~370k average context per turn). Reuse a sub-agent's context
  only for the same lane (a fix round, a follow-up on files it just wrote). Start every new lane
  with a fresh context (T3 `t3_thread_send` `freshContext: true`, or a new delegate) and a short
  handoff: plan section, branch/head, review file, owned paths. Within one lane, the agent works
  to completion and auto-compaction (~500k) keeps it going; never stop a lane early, split it, or
  hand back half-done work because of context size (user, 2026-12-10: stopping at ~200k left five
  lanes partial and cost more in restarts than it saved). Cost control is fresh context per new
  lane, never appending unrelated lanes to one agent (measured: 63% of turns ran above 250k and
  carried 83% of cache reads, almost all from lanes stacked onto old contexts).
- Keep each turn's additions small: batch independent tool calls, read only the lines needed,
  run noisy commands through `repowise distill`, and never paste whole test logs into context.

For GitHub Actions, one owner runs `ci-wait` in a completion-aware background task.
It watches runs registered for HEAD, or accepts a batch of run URLs. Report terminal
results and blockers. Hand off the exact head, run URL/attempt, reviewer command and
receipt so the next agent can resume. For a quota hold, record the reset time.

## Design before building
- Before implementing a design or architecture change, design it with the Matt Pocock
  skills that fit. A new module, seam, interface, policy, pipeline, infra component or a
  refactor all count. The skills: `codebase-design` (deep modules, seams),
  `design-an-interface` (design it twice), `domain-modeling`, `grill-with-docs` (ADRs),
  `improve-codebase-architecture`, `prototype`, `to-spec`; `ask-matt` routes between them.
- Prefer one general policy or mechanism, and existing off-the-shelf tools, over task-specific
  rules and hand-written code. Present that generic design first, and only fall back to a
  special case when a stated constraint forces it.

## Git
Commit finished, verified work without being asked. For dotfiles, commit from `~/.dotfiles` and
push deliberately; a push publishes immediately to a public repository. The dotfiles index is
shared by every session and often holds other sessions' staged files, so commit with an explicit
pathspec (`git -C ~/.dotfiles commit -F <msg> -- <paths>`) and stage nothing you don't commit in
the same command. A pathspec commit takes the whole working file, so name only files whose diff is
entirely yours; leave mixed files to the user. Pause
before pushing ONLY if it would bundle unrelated drift, include secrets, rewrite pushed history,
or land on a protected branch with no feature branch.

## Privilege elevation
- This workstation uses a bounded 15-minute global sudo timestamp so one explicit `sudo -v`
  authentication can cover concurrent trusted agent maintenance. Agents must use `sudo -n`; if
  the ticket is absent or expired, stop and ask the user to run `sudo -v` in their own terminal.
- Do not use repeated `pkexec` or `run0` calls for agent automation: separate agent processes can
  still trigger separate graphical Polkit prompts. Group related privileged changes into one
  reviewed operation where practical, and never start parallel authentication prompts.
- Never read, pipe, log, or store the user's password. Never enable passwordless sudo or an
  infinite timestamp. Revoke the global ticket early with `sudo -K` after maintenance.

## Keybindings
Before binding any shortcut (Hyprland/app/shell), grep the config for the exact modifier+key and
confirm it's free; also scan `hyprctl binds` live. If taken, don't clobber — pick a free mnemonic
and tell the user. Hyprland binds: `~/.config/hypr/bindings.conf`.
Taken (non-exhaustive): SUPER+ALT+ C=Capture · D=Dictation · V=Voice menu · R=Recording · G=Grab.

## UI: real components, never pictures of UI
Build interface elements (text, labels, metadata, tags, colour swatches, grids, cards, menus)
from the toolkit's real widgets: GTK widgets/templates, DOM, QML, terminal UI. Never bake them
into a pre-rendered image (Pillow/ImageMagick compositing) and show that image as the UI. Images
are for picture content only (photos, paintings, thumbnails). If the host can't show a widget,
extend the host (template, patch, plugin) rather than faking it with a bitmap.

## Testing
Fix a bug → write a regression test immediately (TDD preferred).

Frontload implementation and review before compiling. Run the affected tests with explicit
selectors. Coordinate one heavy build at a time across cooperating agents and reuse its target
and binaries. If memory pressure builds, cancel redundant jobs and retain their disk artifacts.
A suspended compiler still holds RAM.

Use the existing Gemma serving instance. Run model comparisons sequentially on one server.
Changing a shared service for a comparison requires an agreed maintenance window.

## Ephemeral scripts and artifacts
- Investigation scripts, probes, one-off migrations, temporary fixtures, debug harnesses, and
  generated reports are ephemeral by default. Delete them before finishing the task.
- A new script may remain only when it has a named recurring caller or is wired into an existing
  test, install, or operations interface. "Might be useful later" is not sufficient.
- Prefer adding reusable behavior to the existing owning module over creating another standalone
  helper. Migrate any unique coverage, then delete superseded or overlapping scripts.
- Before committing, review every newly added executable and scratch artifact. Explicitly remove
  those used only during the investigation and report any intentionally retained script with its
  owner and invocation path.
- Keep bulk builds, tool caches, binaries, model data, source snapshots, archives, databases, and
  acceptance/benchmark fixtures in verified disk-backed, owner-specific storage such as
  `${XDG_CACHE_HOME:-$HOME/.cache}/agent-tmp/<project-or-agent>/`. Set each child’s `TMPDIR` and
  relevant tool build/output roots there before launch; verify the filesystem, since a cache path
  or `TMPDIR` may itself be RAM-backed.
- Paid or irreproducible outputs (LLM judgments, gold labels, bench predictions, receipts, research
  exports) never live in a session scratchpad, `~/.cache`, or `/tmp`: `~/.cache` is its own Btrfs
  subvolume that snapper never snapshots. Write them straight to `~/.local/state/<project>/…`
  (snapshotted with `/home`) or commit them into the repo, and brief sub-agents the same way.
- Use `/tmp`, tmpfs/ramfs, and runtime directories only for small, short-lived scratch, sockets, or
  control metadata—not bulk data. Keep fixture/build data on disk even when a Unix socket needs
  a short path. One exception: a disposable test database cluster may run on the bounded tmpfs its
  project's test-infra owner provisions (measured faster and zero disk writes; user 2026-11-19).
- **Clean up after yourself before reporting done.** Every lane or sub-agent removes what it
  created: its `TMPDIR`/scratch directories, test stacks and containers (never their volumes),
  builder containers, throwaway databases, and `target/` dirs of its own disposable worktrees.
  Delete through `agent-clean` (`agent-clean path …`, `agent-clean [--running] docker …`). It is the
  only allowlisted delete. `rm -rf` on absolute or home paths is denied, and the tool refuses
  anything in use or outside its approved roots. It also permits owned Python bytecode caches
  under `~/bin`, `~/.local/bin` and their dotfile sources; see `agent-clean` for exact scope.
  Inside a `~/Programming/<repo>` checkout it removes explicitly named files that git does not
  track (untracked or ignored: stray tests, `*.pyc`, `core.<pid>`), never tracked, linked or
  secret-like ones. Label containers, networks and images you create
  (`docker run|build|network create --label agent-clean.owner-root=<agent-scratch-dir>`) so
  `docker --owner-root` can prove ownership without a bind; `--image <ref>` removes a labeled image.
  Convention: start each task with `root=$(agent-clean claim --project <repo> --task <x>)` (pass
  `--agent <id>` when you know your subagent id), use it as `TMPDIR` and for bind data, and label
  Docker objects with that exact path. Cleanup is event-driven, never a timer: the
  SessionEnd/SubagentStop hook (`agent-clean hook`) sweeps that session's roots, then stale roots
  and stale agent processes, then each project selector in `~/.config/agent-clean/selectors.conf`.
  A selector decides what is disposable and hands paths to `agent-clean gc`, the one deleter, whose
  one guard keeps anything in use (cwd/exe/fd/mmap), written within 6 h, unowned (no claim,
  `agent-clean register` root, registered worktree or tagged cargo target), dirty/locked, or
  excluded (`oracle`). The sweep is a safety net: still remove what you create before reporting done.
  For a new project's or branch's disposable stack, use `agent-clean [--running] docker
  --owner-root <agent-scratch-dir> <names…>`. Keep its bind data in that owned scratch directory
  and use audit/test/bench/build names; the tool verifies ownership instead of requiring a new
  project-name allowlist entry. Add `--network <name>` for each disposable network exclusively
  attached to those containers; ownership is checked before deletion. `agent-clean docker --help`
  describes the interface.
  Prefer an owner tool where one exists (e.g. `sift-test-infra down`). The coordinator verifies
  cleanup in each hand-back.
  A refused cleanup is a permission bug: report the exact command so the user can fix the
  settings. Never route it through another agent.
- Track ownership of temporary directories and leases; promptly remove owned obsolete artifacts
  after retaining needed evidence through existing project disk handoffs. Before cleanup, check
  ownership and actual references; preserve unowned/live data and byte-verify any needed archive.
  Do not stop services or processes to reclaim it. Report filesystem space freed separately from
  physical RAM recovered.

## Documentation and web research — never answer third-party facts from memory
- **Known libraries, SDKs, CLIs, and developer tools → Context7 MCP first.** Resolve the library ID,
  verify it against the project-pinned version, then fetch a narrow topic (1–2k tokens; 5k+ for
  overviews). Reuse resolved IDs in-session.
- **Use TinyFish for every web search.** Search through the LiteLLM gateway's
  `tinyfish-search` tool and read source pages with `tinyfish-fetch_content`.
  The shell equivalents are `tinyfish search query "<query>"` and
  `tinyfish fetch content get "<url>" --format markdown`. Report a TinyFish
  outage if both interfaces fail. Keep Context7 first for known library documentation.
- **Services/products** (apps, SaaS, hardware, OS features) → use current official documentation as
  evidence; use a search provider to discover the right official page, then current real-world
  fixes/issues.
- **Libraries/models** → after Context7, use official versioned docs, GitHub, and Hugging Face model
  cards/issues as appropriate. Never rely on training memory for a current claim.

## Memory
- Required behavior and durable rules belong in this file or the closest project `AGENTS.md` /
  `CLAUDE.md`; native memory is a recall aid, never the sole authority.
- Curated cross-agent notes live under `~/.claude/memory/`: start with `MEMORY.md`, then read only
  the relevant `tools/*.md` or `domain/*.md`. Add durable cross-project findings there rather than
  bloating this top-level guidance.
- Codex native memories (`~/.codex/memories/`) are generated state. Let Codex manage them; do not
  hand-edit their generated files. claude-mem was removed 2026-09-15 (34 real searches in 4.5
  months); do not reinstall it.



# Shell output distillation — repowise

`repowise distill <cmd>` is the single distillation layer (see Output Distillation below). Run a
command bare when you need exact, unfiltered output — debugging, parsing, anything where a dropped
line changes the answer.

# Codebase navigation
- **repowise** is the default for codebase questions in any indexed repo: `get_context`,
  `search_codebase`, `get_symbol`, `get_health`, `get_change_risk` via MCP, or the `repowise` CLI.
  Ask with domain vocabulary, not paraphrase — retrieval is hybrid and the full-text leg wins on
  literal tokens. Its findings are candidates, not verdicts.
- **Never use `get_answer` / `get_why` / `repowise ask` / `repowise why`.** They are the only
  repowise surfaces that spend an LLM call, and the model doing that synthesis is a local one whose
  output quality does not justify it. The *retrieval* underneath is good; the paraphrase written
  over it is not, and a fluent wrong summary of correct hits costs more than it saves. Use the
  retrieval-only tools and synthesize yourself — you see the same hits `get_answer` would.
- **Freshness:** sift's repowise index refreshes about 60 s after a commit, at most every 5 min
  (`.moon/hooks/repowise-debounced-update.sh`, user timer). No analysis is disabled; only the
  incremental-graph patch cache is off (`REPOWISE_INCREMENTAL_GRAPH=0`). If a response has
  `_meta.index_behind: true`, catch up with `repowise update --index-only --defer-docs`
  (`--working-tree` for uncommitted work). Wiki pages are on demand only: `repowise update --docs`.
- **graphify** was removed on 2026-11-20 at the owner's request (tool, skills, hooks, merge
  driver). Do not reinstall it or regenerate `graphify-out/`.
- **code-intel** (`/code-intel`) fans out to two legs: codebase-memory-mcp structure and Sift content.

<!-- REPOWISE_DISTILL:START — Do not edit below this line. Auto-generated by Repowise. -->
### Output Distillation

- Prefer `repowise distill <cmd>` for noisy commands — test runs, builds, `git status`/`log`/`diff`, searches, file listings. It runs the command unchanged (exit code preserved) and prints a compact, errors-first rendering; every error line survives.
- Output may contain a marker like `[repowise#a1b2c3d4e5f6: 230 lines omitted (~6.1k tokens); restore: repowise expand a1b2c3d4e5f6]`. The omitted content is fully preserved — run `repowise expand <ref>` to retrieve it, or `repowise expand <ref> -q <regex>` for just the matching lines.
- Never re-run a command to see omitted output; expand the marker instead.
- For structure-level questions about a large indexed file ("what's in here", "which function handles X"), `get_context(["path"], include=["skeleton"])` returns the file with bodies elided — every signature plus the bodies of the most central symbols — at a fraction of the cost of a full Read.
<!-- REPOWISE_DISTILL:END -->
