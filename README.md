<div align="center">

# Dynamic Workflow

**A native Mac app to design, run and follow multi-agent workflows.**
See your agents, their loops and their handoffs as a graph, not as a wall of code.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111?logo=apple&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-Swift%20Package%20Manager-F05138?logo=swift&logoColor=white)
![Node 22+](https://img.shields.io/badge/Node.js-22%2B-339933?logo=nodedotjs&logoColor=white)
![Harnesses](https://img.shields.io/badge/harnesses-Claude%20Code%20%C2%B7%20Codex%20%C2%B7%20OpenCode-6e56cf)

<br>

<img src="docs/images/harnesses.png" alt="The Design view: a workflow graph with agents on three harnesses and the agent inspector" width="920">

</div>

<br>

Dynamic Workflow is the desktop client of [`workflow-runtime`](../workflow-runtime). A workflow is a plain JavaScript script that decides which agents run, in what order, in parallel or in a loop. The app turns that script into a living diagram you can read, edit and launch, and it follows every run while it happens.

The script stays the source of truth. Whatever you change in the interface (a prompt, a model, a harness, an agent's tools) is written back to the JavaScript file, and the app never executes a workflow itself: every run goes through the runtime.

## Highlights

- **A graph you can read.** Phases, parallel branches and loops are drawn as they are in the script. Each card shows its harness, its access (read-only or can write) and its line in the file.
- **Mix harnesses in one workflow.** Claude Code plans, Codex builds, OpenCode tests. Switch an agent's harness with one click, or force the harnesses a whole workflow may use.
- **A Builder that writes workflows for you.** Describe the job in plain language, answer a few clarifying questions, review the proposed graph, then create the workflow.
- **Live runs.** Follow agents on a board or in the graph, open any agent to see its messages and tool calls as they stream, and watch tokens, duration and budget.
- **Failures you can act on.** A failed agent gets a cause and three exits: reconnect, retry, or hand it to another harness. Answers that are still valid are reused.
- **Permission gaps stay visible.** When a harness cannot enforce a permission, the interface says so instead of hiding it.
- **Local and private.** Keys and MCP secrets live in the macOS Keychain. Everything else stays in a folder on your Mac.
- **French and English**, switchable live from the title bar.

## Tour

### Board

Every workflow sorted by its latest state: running, waiting for you, ready, completed. Start from a template or open any script from disk.

<img src="docs/images/board.png" alt="The Board with workflows grouped by state and three starter templates" width="920">

### Design

Click a card to open the inspector: prompt, access, options and the exact JavaScript behind it. Right-click a card to change its harness immediately. Anything computed in the script stays editable in the code.

<img src="docs/images/design.png" alt="The Design view with an agent selected and its prompt open in the inspector" width="920">

### Builder

Ask for a workflow in your own words. Name a harness to impose it on a role or on the whole workflow ("Codex writes, Claude Code reviews"). Pick a project folder and the Builder reads its structure, never its code, and tells you what it explored. Every proposal is checked by the runtime before you see it.

<img src="docs/images/builder.png" alt="The Builder asking a clarifying question next to the current workflow graph" width="920">

### Run

While a workflow runs, the Design tab shows a banner that leads to the Run tab. The summary strip counts finished agents out of the planned total, duration, tokens, cost reported by the harnesses and budget.

<table>
  <tr>
    <td width="50%"><img src="docs/images/run-graph.png" alt="A running workflow drawn as a graph, each card in its harness colour"></td>
    <td width="50%"><img src="docs/images/run-board.png" alt="The agent board with upcoming, running, to check and completed columns"></td>
  </tr>
  <tr>
    <td align="center"><sub>The running graph</sub></td>
    <td align="center"><sub>The agent board</sub></td>
  </tr>
</table>

Open an agent to read its live stream: what it says, the commands it runs, the files it edits.

<img src="docs/images/run-agent.png" alt="An agent detail view streaming its messages and tool calls" width="920">

## Install

Requirements: macOS 14 or later, the Xcode command line tools and Node.js 22 or later. Keep `workflow-app` and `workflow-runtime` side by side.

```sh
git clone git@github.com:theosorus/workflow-runtime.git
git clone git@github.com:theosorus/workflow-app.git
cd workflow-app
./scripts/build-app.sh
open "dist/Dynamic Workflow.app"
```

The app looks for `workflow-runtime/dist/cli.js` in the project, then for `dw` in your `PATH`. If you move the bundle, pick the CLI under **Connections > Local runtime**. The bundle is ad hoc signed, for local use.

## Use it

### Connect a provider

By default the app reuses the sessions you already opened in `claude`, `codex` and `opencode`. Open **Connections** (`⌘,`) to register a key, an endpoint or a provider for any of them, or keep the connection the harness already has. Keys and MCP secrets go to the Keychain. The same screen adds the skills and MCP servers your workflows can reuse. [Harness contract and quirks](../workflow-runtime/docs/harness-profiles.md)

### Create a workflow

1. Click **+ Workflow** (`⌘N`) and describe what your agents should do. The logos under the message show the recognized harnesses; click one to impose it. The runtime checks every proposed agent against that choice.
2. The button on the left chooses who writes the script. **Scope** sets the size, the clarifications and the constraints.
3. Review the proposal as a graph or as JavaScript, ask for changes, then click **Create workflow**.

**Edit with Builder** starts again from the open script. **Apply to script** adds the proposal to your pending edits and **Save** writes the file.

### Launch and follow

1. **Run** (`⌘R`) opens a sheet with the script's harnesses, the working folder, the parameters and the limits. **Simulate** tests the path without any provider. **Switch to real** authorizes the harnesses a script names while the workflow is in simulation.
2. With no model ticked, each harness uses the model from its own configuration. The **Models** tab restricts the choice.
3. Three tabs separate building from following: **Design** (`⌘1`), **Run** (`⌘2`) and **Script** (`⌘3`). Click a step or a card for the live detail of an agent, and press `Esc` or `⌘[` to come back. A notification tells you when a run ends while the app is in the background.

### Keyboard

| Shortcut | Action |
| --- | --- |
| `⌘N` | New workflow with the Builder |
| `⇧⌘N` | New script by hand |
| `⌘O` | Add an existing script |
| `⌘R` | Run |
| `⌘1` `⌘2` `⌘3` | Design, Run, Script |
| `⌘K` | Search everywhere |
| `⌘,` | Connections |

### Language

The **FR / EN** button in the title bar switches the whole interface at once, menus, help and messages already received included. **System** follows the first preferred language of your Mac, French or English, and falls back to French. Existing scripts, conversations and results are never rewritten. Each call to `dw` carries an explicit `--lang`, and the public message descriptors let the app redisplay runtime messages in the current language without interrupting a run. See [i18n](../workflow-runtime/docs/i18n.md).

### Where your data lives

Connections, library, conversations and logs are in `~/Library/Application Support/Dynamic Workflow`. Logs can contain agent inputs and results. Removing a workflow from the board leaves its file on disk.

## Verify

```sh
./scripts/smoke.sh
./.agents/skills/workflow-app-visual/scripts/feedback.sh
```

The integration test covers model discovery, per-workflow policy, the Builder dialogue, simulation and resume. The visual test drives the SwiftUI interface in an offscreen window with simulated data and writes a JSON report with PNGs. An optional `real` suite replays the full journey with the harnesses installed on your machine and spends credits.

The screenshots in this README come from the same tooling, with the interface in English and simulated runs:

```sh
DW_CAPTURE_LANG=en .agents/skills/workflow-app-visual/scripts/capture.sh --screens all --size 1200x780
```

## Project map

| | |
| --- | --- |
| [`workflow-runtime`](../workflow-runtime) | The engine and the `dw` CLI. The app talks to it only through its public interface: CLI, local API and event stream. |
| `Sources/WorkflowStudio` | The SwiftUI app. |
| `scripts/` | Build, install and smoke test scripts. |
| `.agents/skills/workflow-app-visual` | Screenshot capture and UI journey tests. |

Design notes, written in French: [UX audit](docs/ux-audit.md) · [Interface vision](docs/vision-ui.md) · [Decisions](docs/decisions.md) · [Open questions](docs/open-questions.md)
