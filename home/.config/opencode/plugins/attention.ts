import { accessSync, constants } from "node:fs"
import { spawn } from "node:child_process"

// Opencode (V2 plugin API) → Hyprland attention pill connector.
//
// Thin connector. All tagging logic lives in ~/.claude/hooks/attention.sh,
// which auto-detects the agent (claude / codex / opencode / gemini /
// copilot / aider) from the process tree and finds the parent terminal's
// Hyprland window. The same script is invoked from Claude's settings.json
// and Codex's hooks.json — single source of truth for the hyprctl tag
// dance and the agent-id vocabulary.
//
// Semantics mirror Claude's (Notification → set, Stop → clear):
//
//   permission.asked         SET     agent is BLOCKED on a user decision
//   form.created             SET     agent is BLOCKED on an MCP input request
//   session.execution.failed SET     agent crashed / errored, needs eyes
//   session.idle             CLEAR   turn ended, no longer blocking
//
// Idle covers the "permission was replied, agent finished" case too —
// when the user replies, opencode goes busy → idle, so idle fires last
// and clears the tag.

const HOOK = `${process.env.HOME}/.claude/hooks/attention.sh`

const SET_EVENTS = [
  "permission.asked",
  "form.created",
  "session.execution.failed",
] as const
const CLEAR_EVENTS = ["session.idle"] as const

function fire(action: "set" | "clear") {
  // Never let an attention update bubble up and kill the turn. If hyprctl/jq
  // fails the bar simply doesn't update. Explicit `opencode` override so
  // process-tree detection can't mis-attribute when invoked from a wrapper.
  try {
    const child = spawn("bash", [HOOK, action, "opencode"], {
      stdio: "ignore",
      detached: true,
    })
    child.on("error", () => {})
    child.unref()
  } catch {
    // swallow — see above
  }
}

export default {
  id: "attention",
  async setup(ctx: any) {
    // Fail fast if the connector script isn't there. Don't crash opencode —
    // just refuse to subscribe, the bar's idle glyph stays visible.
    try {
      accessSync(HOOK, constants.X_OK)
    } catch {
      console.warn(`[attention] hook script missing or not executable: ${HOOK} — plugin disabled`)
      return
    }

    const controller = new AbortController()

    void (async () => {
      for await (const event of ctx.event.subscribe({
        types: [...SET_EVENTS, ...CLEAR_EVENTS],
        signal: controller.signal,
      })) {
        fire((CLEAR_EVENTS as readonly string[]).includes(event.type) ? "clear" : "set")
      }
    })()

    return () => controller.abort()
  },
}
