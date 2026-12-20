# App-specific decisions

Cross-cutting decisions (runtime, format, harnesses) are in the `workflow-runtime` repo, `docs/decisions.md`. These apply them on the app side.

## A1. Mac app, local

2026-12-15. The main client is a Mac app that runs locally (D12 on the runtime side).

## A2. Client of the runtime, built after it

2026-12-15. Separate repo, built once the runtime's public interface is available. No import of its internal code (D3 on the runtime side).

## A3. The JS script is the source of truth

2026-12-15. The interface reads and edits the script; it does not keep its own version of a workflow (D10 on the runtime side).

## A4. Visuals first

2026-12-15. Most of the app's effort goes into the graphical view of workflows and the editing of agents from that view.

## A5. First version in SwiftUI

2026-12-16. SwiftUI and Swift Package Manager produce the local macOS bundle. The graph uses a static layout and agent activity goes through the NDJSON events of `dw`.

## A6. Script analysis by the CLI

2026-12-16. `dw graph` provides a static graph and the ranges of agent arguments. The inspector replaces these ranges in the script. Computed prompt expressions are edited in the Script tab. Structural editing of JavaScript remains an open question.

## A7. Local profiles and per-workflow settings

2026-12-16. The app keeps the providers and the authorization rules per harness. The Keychain keeps the keys and MCP secrets. `dw` receives the profiles of the selected harnesses at launch. Arguments and limits can be remembered per workflow, and the launch parameters travel with the local reference to a run to allow resuming.

## A8. Builder conversation and proposal

2026-12-16. The builder goes through `dw builder`. The app keeps the conversations, presents the validated proposal as a graph and lets the user choose to apply it or to create a file. The framing covers size, clarification questions, parameterizable inputs, the verification step and read-only mode.

## A9. Shared connections and per-workflow policy

2026-12-16. This decision refines A7. Keys, endpoints, providers and resource definitions are shared in the app. Each workflow remembers its connection per harness, the ticked models, the permissions, the resources and the launch harness in the local library. `dw models` discovers the models available for the selected connection. Ticking a model authorizes its use without changing Simulation mode. The settings already remembered for a workflow are migrated on first load.

## A10. Conversation model and provenance

2026-12-16. The choice of author belongs to the Builder conversation. Each answer keeps the harness and the identifier of the model that produced it. The author model and the models allowed to run the workflow have separate settings.

## A11. Launching a proposal and answering the Builder

2026-12-16. The Builder assigns its harness to the agents whose script leaves the choice open. On save, it initializes the connection and the run model when the workflow has not yet chosen any for that harness. The launch sheet shows this choice and offers a one-off simulation that keeps the workflow's settings. Clarifications present clickable choices and also accept a free-form answer.

## A12. Board, framed panel and state colors

2026-12-17. The interface is inspired by Orchestrator, at the user's request. The home screen is a board with one card per workflow, sorted by its latest state (running, your turn, ready to run, completed). A running execution shows the same board for its agents. Surfaces are neutral, the main action is white and a single color designates a state. Red is reserved for what is waiting on the user.

## A13. Harnesses are recognized by their real logo

2026-12-17. Agent cards, the graph, the inspector, the history and the launch use the logos of Claude Code, Codex and OpenCode. Their paths come from `@lobehub/icons-static-svg` 1.107.0 (MIT license) and are embedded in `HarnessLogo.swift`, with no dependency. The harness tint stays discreet to leave the color to states.

## A14. A requested harness is enough to launch

2026-12-17. This decision refines A9, A10 and A11.

- Naming a harness in the request, or choosing it on a card, authorizes it in the workflow. Launching remains an explicit click.
- With no model ticked, a harness uses the model set in its own configuration. Ticking models restricts the choice. A connection with a custom endpoint still requires a model, because it has no default.
- A new conversation reuses the last model used with the Builder.
- The proposed working folder is the one the request mentions, otherwise the last project used.

Reason: "only Codex harnesses" produced a workflow left in simulation, with no model ticked, that failed at launch.

## A15. Tracking on the graph and targeted retry

2026-12-17. The `dw` events designate the graph node each call comes from. The graph therefore shows progress on the script's cards, as long as the open script is the one that was launched. A failed agent can be retried as is or handed to another harness. This choice modifies the script, then goes through `dw` resume. The "Garder les réponses des agents en lecture seule" checkbox corresponds to `--trust-read-only`. It is ticked when the resume starts from a failed agent, and unticked from the history.

## A16. Reading results as documents

2026-12-17. Agent answers are formatted (headings, lists, tables, code) in the summary as well as in the fields of a structured result. Fields follow the script's order. A link's destination is always displayed. Permission limits remain visible after the result and in each agent's detail. A diff keeps its lines and signs, in color.

"Apply" in an agent's inspector carries its changes over to the script and saves the file in the same gesture (commit 7fc43a4). "Save" is only offered for a change made elsewhere, for example in the JavaScript editor.

Modified files come before the result, with a Finder shortcut. The app lists only the edits confirmed by the agent's tool. A shell command can modify other files: the list does not replace `git diff`. Isolated copies (`worktree`) that contain changes are listed separately, because their content is not in the working folder.

## A17. The Builder works on a project folder

2026-12-18. The Builder receives the project folder (`dw builder --cwd`) to design a suitable workflow. It sees the project map prepared by the runtime (tree, instructions, commands, Git state) and can explore its structure. It does not read the code: diagnosing is the workflow's job. The folder is chosen in the request: menu, recent folders with their parent folder, or drag-and-drop of a folder or one of its files. Each answer states what the Builder explored ("Structure explorée"). A folder that has disappeared blocks sending, with an explanation. The workflow created takes this folder as its working folder.

Reason: without the folder, the Builder designed the workflow blind. With code reading, it diagnosed in place of the workflow and froze its hypotheses in the instructions.

## A18. Harness buttons impose a verified rule

2026-12-18. A click on a harness logo in the request imposes it on the workflow, a second click removes it. The choice is remembered in the conversation and sent separately from the text (`allowedHarnesses`). The runtime gives it to the Builder, then checks every agent of the proposed script and has deviations corrected. Your message bubble indicates the imposed harnesses. Naming a harness in the text remains possible for a specific role, but it is only a hint.

Reason: a sentence added to the text ("With OpenCode: ...") remained a suggestion that the model could ignore, and nothing verified the proposal.

## A19. A refused model is replaced, not reconnected

2026-12-18. When a provider refuses a model (subscription, access), the error says so and does not suggest reconnecting. The retry offers "avec <modèle du workflow>", which removes the model written in the failed agents, then resumes the run. OpenCode cards show the provider ("openrouter · mistral-5-flash"), because the same model can go through one provider and be refused by another. The Builder receives its own model as the default model of its harness.

Reason: the Builder had written `mistral/mistral-5-flash` instead of `openrouter/mistralai/mistral-5-flash`. The app then advised reconnecting, and the retry made the same call again.

## A20. A worktree outside a Git repository is flagged before launch

2026-12-18. If a script agent works in a worktree (`isolation: "worktree"`) and the working folder is not in a Git repository, the launch sheet flags it before the run. An agent's `WORKTREE` error is explained in French, with what to do.

## A21. Animations cost the main thread nothing

2026-12-18. The "running" indicator is animated by Core Animation, in the display server, and not by a SwiftUI `TimelineView`. Periodic clocks share the same origin (`Date.wholeSeconds`): several timers trigger a single update per second.

Reason: measured during a run, each indicator made the whole window recompute and re-layout ten times per second. The app used a full core (about 100% CPU) as long as a run was going, whatever the screen. After the fix: about 0.5%.

## A22. Build and follow in two separate tabs

2026-12-18. The workflow tabs are, in order, Design, Run and Script. Design is for editing the graph, with no run state on the cards; during a run, a banner leads to Run. Run shows a tracking strip (agents finished out of the planned total with those running, failed and upcoming, duration, input, output and cache tokens, cost reported by the harnesses, budget consumed), then, depending on the choice remembered in the library, the launched graph or the agent board. On the graph, a step opens its agent or the list of its agents in a panel; after the run, this panel shows the summary. An agent's detail has a Back button (Esc) and the title bar button (⌘[) first leaves the agent before leaving the workflow.

Reason: on the graph, a click during a run opened the editing inspector instead of the agent's tools, and coming back from an agent's detail required finding "Tableau des agents" in the list. As in n8n, editing and run tracking each get their own space. The script, less used day to day, comes last.

## A23. Interface language and public descriptors

2026-12-18. The app offers French and English with a visible FR / EN button. The `system`, `fr` or `en` preference is kept in `Library.json`; an archive without a preference uses `system`. `system` reads only the Mac's first preferred language: base `fr` or `en`, otherwise falls back to `fr`. The switch is immediate in views, menus, help, accessibility labels, numbers, dates and plurals, without rewriting the user's scripts, conversations or results.

Each `dw` process receives `--lang fr|en`, never `system`, including calls from the settings. `DW_LANG` is removed from the forwarded environment. The optional public descriptors `code`, `messageKey`, `params`, `origin`, `locale` and `localizedMessage` are kept in states and receipts. Their rendering follows the app's current language, then French, then the explicitly identified original text; a running run is neither stopped nor restarted. The `harness`, `script` and `user` texts are never pseudo-translated. The app and the runtime communicate only through the CLI and the versioned JSON/NDJSON envelopes, with no import of internal code.


## A24. Traces sent to Phoenix, set in Connections

2026-12-20. Connections > Local engine ("Moteur local") offers "Envoyer les traces" and an address, `http://127.0.0.1:6006` by default (Phoenix installed on the Mac). When enabled, each `dw` process receives `DW_TRACES_ENDPOINT`; when disabled, the variable is removed even if the app inherited it. Each Builder turn also receives `DW_TRACES_SESSION`, the conversation id, so that Phoenix groups its turns. "Ouvrir les traces" opens the address in the browser, from the setting or from search (⌘K). The settings remain readable by earlier versions: both fields are optional.

Reason: to review all calls, Builder included, in a tool built for that. The runtime produces the traces (runtime D25); the app only chooses the address.

## A25. App installed in /Applications

2026-12-20. `scripts/build-app.sh` installs the app in `/Applications` instead of `dist/`, through the same atomic swap as before: an open version keeps running and the next launch opens the new one. `WORKFLOW_APP_OUTPUT_DIR` chooses another folder. The script records in `Info.plist` (key `DWWorkspace`) the folder that contains `workflow-runtime`. The app looks there for `workflow-runtime/dist/cli.js` after its own location and the current folder, before `dw` in the PATH. A path chosen in Connections still takes priority.

Reason: the user wants the app in their Applications folder, updated at every build. Without the recorded folder, the app installed outside the project could no longer find the engine, because `dw` is not in the PATH.
