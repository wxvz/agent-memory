---
name: agent-memory-handoff
description: Persist conversation context to the Agent Memory graph so other agents can continue work seamlessly. Use when ending a session, handing off work to another agent, or when the user says "handoff", "save context", "remember this", "pick up later", or wants to preserve work state for future sessions.
argument-hint: "What context should the next agent have?"
---

# Agent Memory Handoff

Persist conversation summaries to Graphiti so other agents can continue work seamlessly. Unlike file-based handoffs, Graphiti stores context as a queryable knowledge graph with entities, facts, and relationships.

## When to Use

- End of a work session that another agent will continue
- Complex multi-session tasks that span days/weeks
- Preserving decisions, blockers, and context across tool switches
- When the user says "handoff", "save this", "remember", or "pick up later"

## Core Principle: Update, Don't Multiply

**Maintain ONE living handoff per project/workspace. Update it in place; only create a new note when absolutely necessary.**

Too many handoff notes make the graph noisy and the "current state" ambiguous. Default to updating the existing handoff for this workspace rather than adding another one.

Graphiti episodes are immutable — there is no `update_episode` tool. "Updating" therefore means: **search for the existing handoff → merge new state into it → `delete_episode` the old episode → `add_memory` the consolidated replacement** under the same stable name.

Create a *separate* handoff ONLY when:
- The work is for a genuinely different project/workspace, or
- The topic is unrelated to the existing handoff and merging would lose clarity.

When in doubt, update the existing one.

## The `group_id`

All Agent Memory tools read/write under a default group. The installer sets this to `agent-memory` by default (configurable via `GRAPHITI_GROUP_ID` in `.env`). Every example below assumes that default. If you've changed it, substitute your group in the `group_id` / `group_ids` fields.

## Handoff Structure

Create a JSON handoff document with these fields:

```json
{
  "handoff_id": "<uuid, stable across updates for this workspace>",
  "episode_uuid": "<uuid of the Graphiti episode, reused on every update>",
  "created_at": "<ISO timestamp of first save>",
  "updated_at": "<ISO timestamp of latest update>",
  "revision": "<integer, incremented on each update>",
  "workspace": "<workspace path>",
  "session_type": "coding|debugging|planning|review",
  "summary": "<2-3 sentence overview of current state, rewritten on each update>",
  "current_state": {
    "completed": ["<list of completed tasks>"],
    "in_progress": ["<tasks started but not finished>"],
    "blocked": ["<tasks blocked and why>"]
  },
  "key_decisions": [
    {
      "decision": "<what was decided>",
      "rationale": "<why>",
      "alternatives_considered": ["<other options>"]
    }
  ],
  "artifacts": {
    "files_modified": ["<paths>"],
    "files_created": ["<paths>"],
    "commits": ["<commit hashes>"],
    "prs": ["<PR URLs>"],
    "issues": ["<issue URLs>"]
  },
  "context_for_next_agent": {
    "next_steps": ["<ordered list of what to do next>"],
    "suggested_skills": ["<skills the next agent should invoke>"],
    "warnings": ["<gotchas, edge cases, things that didn't work>"],
    "relevant_files": ["<files the next agent should read first>"]
  },
  "sensitive_redacted": true
}
```

## Saving a Handoff (Update-First)

### Step 0: Find the Existing Handoff (do this FIRST)

Before writing anything, look for a handoff that already exists for this workspace so you can update it instead of creating a duplicate.

Use a deterministic, stable name per workspace: `Handoff: <workspace-basename>` (for example, `Handoff: my-app`). Do NOT put timestamps, uuids, or session titles in the name — that is what makes prior handoffs unfindable.

```
server: agent-memory
toolName: get_episodes
arguments:
  group_ids: ["agent-memory"]
  max_episodes: 20
```

Note: `get_episodes` takes `group_ids` (a list) and `max_episodes` — not `group_id`/`last_n`. Each returned episode includes its `uuid` and `name`.

Also search by name/topic to be safe:

```
server: agent-memory
toolName: search_nodes
arguments:
  query: "Handoff <workspace-basename>"
  group_ids: ["agent-memory"]
  max_nodes: 5
```

Identify whether an episode named `Handoff: <workspace-basename>` already exists, and capture its episode `uuid` (also stored as `episode_uuid` inside the prior body) — you need it to delete and replace the old version. If none exists, this is a genuine first-time create.

### Step 1: Gather Context

Review the conversation and extract:
- What the user asked for
- What was accomplished
- What decisions were made
- What's left to do
- Any blockers or warnings

### Step 2: Build (or Merge) the Handoff Document

- **If updating:** start from the existing handoff body. Keep `handoff_id`, `episode_uuid`, and `created_at` unchanged. Set `updated_at` to now and increment `revision`. Move finished items from `in_progress` to `completed`, refresh `next_steps`, and rewrite `summary` to reflect the *current* state. Drop stale items rather than letting the document grow forever.
- **If creating:** generate a new `handoff_id` and a new `episode_uuid`, set `revision: 1`, and `created_at` = `updated_at` = now.

Do NOT duplicate content already in commits, PRs, issues, or other artifacts. Reference them by path/URL instead.

Redact sensitive information:
- API keys, passwords, tokens
- Personal identifiable information
- Internal URLs that shouldn't be shared

### Step 3: Save to Graphiti

**If updating an existing handoff**, delete the stale episode first so only one canonical handoff remains:

```
server: agent-memory
toolName: delete_episode
arguments:
  uuid: "<uuid of the old handoff episode from Step 0>"
```

Then add the consolidated handoff (this is also the only call needed for a first-time create). Pass an explicit `uuid` so the episode keeps a **stable identity** across updates — reuse the same `uuid` every time for this workspace and store it in the document's `episode_uuid` field:

```
server: agent-memory
toolName: add_memory
arguments:
  name: "Handoff: <workspace-basename>"
  episode_body: <JSON string of handoff document>
  source: "json"
  source_description: "Agent session handoff"
  group_id: "agent-memory"
  uuid: "<stable episode uuid, same across revisions>"
```

**Important:**
- Always reuse the SAME stable `name` (`Handoff: <workspace-basename>`) and `uuid` so the next agent can find, delete, and replace it deterministically.
- Generate the `uuid` once on first save; on every update, `delete_episode` that uuid, then `add_memory` with the same uuid. Record it as `episode_uuid` in the body so future agents don't have to search for it.
- Always use `group_id: "agent-memory"` (the default group) so handoffs are discoverable across all agent contexts. The workspace is captured in the document's `workspace` field for filtering.
- Only skip the delete + use a new name/uuid when creating a deliberately separate handoff (different project/unrelated topic — see Core Principle).

### Step 4: Confirm to User

Tell the user:
- Whether you **updated** the existing handoff or **created** a new one (and why, if new)
- The handoff ID and revision number for reference
- How to retrieve it: "Use /agent-memory-handoff retrieve to search for this context"

## Retrieving Handoffs

When starting a new session or when the user asks to "pick up where we left off":

### Search by Workspace or Topic

```
server: agent-memory
toolName: search_memory_facts
arguments:
  query: "handoff <workspace-name or topic>"
  max_facts: 5
```

Or search for entities:

```
server: agent-memory
toolName: search_nodes
arguments:
  query: "<what the user wants to continue working on>"
  max_nodes: 5
```

**Note:** No `group_ids` parameter is needed since all handoffs use the default `agent-memory` group. Include the workspace name or project name in the query for more relevant results.

### Present Retrieved Context

When you find relevant handoffs:
1. Show the summary and current state
2. List the next steps
3. Read the relevant files mentioned
4. Ask if the user wants to continue with the suggested next steps

## Examples

### Saving a Handoff (updating the existing one)

User: "I need to stop, save this so I can pick up later"

Agent actions:
1. Search for an existing `Handoff: <workspace>` episode and capture its uuid
2. Merge today's progress into the prior handoff body (bump `revision`, set `updated_at`)
3. `delete_episode` the old episode, then `add_memory` the consolidated version under the same name
4. Confirm: "Updated your handoff for `my-app` (rev 3). When you return, say 'pick up the auth refactor' and I'll retrieve the context."

### Saving a Handoff (first time / new project)

User: "Save this, it's a brand-new investigation"

Agent actions:
1. Search — no existing handoff for this workspace
2. Build a fresh handoff JSON (`revision: 1`)
3. `add_memory` with name `Handoff: <workspace>`
4. Confirm: "Created a new handoff for `my-app` (rev 1)."

### Retrieving a Handoff

User: "Pick up where we left off on the booking flow"

Agent actions:
1. Call `search_memory_facts` with query "booking flow handoff"
2. Find the relevant handoff
3. Present: "Found your last session from June 1. You completed X, Y was in progress. Next steps were..."
4. Ask: "Should I continue with the next step?"

## Tips

- **Update, don't multiply** — one living handoff per workspace. Search first; only create a new note when it's a genuinely different project or unrelated topic.
- Use a **stable, deterministic name** (`Handoff: <workspace-basename>`) so the next agent can find and update it. Keep timestamps/uuids/revisions inside the body, never in the name.
- To "update" an immutable episode: `delete_episode` the old one, then `add_memory` the merged version under the same name.
- When merging, prune stale items (move done work to `completed`, drop obsolete next steps) so the document stays current instead of growing unbounded.
- Always use `group_id: "agent-memory"` — the default group that all agents can query without special configuration.
- Include the workspace path in the handoff document so agents can filter by project when needed.
- If a handoff references files that may have changed, note this as a warning.
