# workflow-app

Mac app for creating and driving dynamic workflows. The overall context (vision, decisions, Claude Code format) lives in the `workflow-runtime` repo, in the `docs/` folder (locally: `../workflow-runtime/docs/`). Read it before any architecture decision.

## Status

First local version in SwiftUI and Swift Package Manager. The app uses the `dw` commands and events. The decisions for this version are in `docs/decisions.md`.

## Project rules

1. The app is one client of the runtime among others. It goes only through the runtime's public interface (CLI, local API, event stream) and never imports its internal code.
2. The app does not run workflows itself: every run goes through the runtime.
3. The JS script is the source of truth for a workflow. Any change made in the interface (prompt, model, harness, an agent's tools) is translated into a change to the script.
4. Most of the work in this repo is the graphical part: agents, interactions, loops and phases must be readable visually, not in a series of forms.
5. If the app needs a capability that the runtime lacks, it is added to the runtime, not to the app.
6. The permission gaps reported by the runtime (what a harness cannot enforce) are visible in the interface.

## Where things are

- `docs/vision-ui.md`: expected features
- `docs/decisions.md`: app-specific decisions
- `docs/open-questions.md`: open UI choices

When a question is settled with the user: remove it from `open-questions.md` and add it to `decisions.md` with the date and the reason.

## Commits

One commit = one coherent change (a feature, a fix, a refactor). Never a catch-all commit.

1. Before committing, read `git status` and `git diff`. If there are several independent changes in the working tree, split them into as many commits.
2. Stage the commit's files explicitly (`git add <files>`), never `git add .` or `git add -A`. If a file mixes two changes, use `git add -p`.
3. Typical split, in this order when they coexist: preparatory refactor, model or logic, SwiftUI view, runtime integration, docs and decisions. A feature that touches several layers can form a single commit if the layers are not useful separately.
4. Every commit must compile (`swift build`). Do not commit a broken state while waiting for the next commit.
5. Commit as you go, as soon as a unit is finished, without waiting for the end of the task.
6. Message in English, in the imperative, one subject line describing the visible effect or the reason (for example "Let the Builder force harnesses by clicking their logo"). If the why is not obvious, add it in the message body. The existing history is in French, but new commits are in English.
7. No agent signature in the message (no `Co-Authored-By`, no mention of Claude or Anthropic): the commit is signed by the repo owner alone.
8. Do not include in a commit unrelated changes that were already there before the current task: leave them out of the index.

## Language

Docs and discussions in English, code identifiers and commit messages in English.
