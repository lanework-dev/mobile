# Instructions for AI agents

This file holds what is particular to this repo. How to use the Lanework
board comes with the `lanework` MCP server's instructions, not from here.
Follow these conventions while always respecting the user's latest explicit
instructions. The sibling desktop repo (`fuongz/lanework`) has the house style
this file is adapted from.

## Lanework board

Cards for this repo will live on a Lanework board through the `lanework` MCP
server. **The board does not exist yet: ask the user** to create it (and say
which id to use) before tracking work. If the server is not connected, say so
and stop rather than tracking the work another way (never as a local file).
Once it exists, follow the server's instructions for writing cards and working
them, and the lane order `todo` → `processing` → `review` → `done` (or
`dropped`). Tick boxes only for what you verified yourself.

## What this repo is

A companion app for the Lanework desktop app (iOS first). Layout and decisions:
[docs/architecture.md](docs/architecture.md). Protocol types live first in
`github.com/lanework-dev/contracts`; the Swift models in `LaneworkProtocol`
mirror them, never the other way round.

## Platforms

One folder per platform: `ios/` (SwiftUI, active) and `android/` (reserved, not
started). **A change in `ios/` never edits `android/`, and the reverse.** The
platform rules live in [ios/AGENTS.md](ios/AGENTS.md) and
[android/AGENTS.md](android/AGENTS.md); read the one for the platform you touch.
Shared things live at the root: `docs/`, `LICENSE`, CI, `mise.toml`.

## Where artifacts go

Agent working files live under `.agents/` (`scratch/`, `artifacts/`,
`research/`, all git-ignored). Use `YYYY-MM-DD` in dated filenames. The plan
lives in the agent's own session plan tool, not a shared file. For read-only
requests (review, explanation), do not create or change cards or files unless
the user explicitly authorizes it.

## Verification before done

- Never mark a task complete without proving it works: the platform's tasks
  (iOS: `mise run ios:build` and `mise run ios:lint`). If it can't run, say so plainly and state the remaining risk.
- End every completed task with a **"What's next for you"** handoff.

## Git commits

- Commit locally after completing and verifying a task unless told not to; do
  not push unless asked. Never amend or rewrite commits unless asked.
- **Conventional Commits**: `<type>(<scope>): <short imperative summary>`,
  e.g. `feat(pairing): parse pairing links`. Mark breaking changes with `!`.
- Review the staged diff first; stage only task-related files.
- **Co-author trailers name the agent, never the model.** End the message with
  one line per agent that wrote part of the change, and nothing else:
  `Co-Authored-By: Claude <noreply@anthropic.com>` for Claude Code,
  `Co-Authored-By: Codex <noreply@openai.com>` for Codex.
