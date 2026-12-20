# Open questions on the app side

Nothing here is decided. Questions that also affect the runtime point to `workflow-runtime/docs/open-questions.md`.

### QA2. Graph and script synchronization

The first version shows the runtime's static analysis and edits agent arguments (A6). Still to decide: a canonical form and structural editing of the graph (runtime Q13 and Q14).

### QA3. Representing the dynamic part

The graph shows the real state of each card and, for a loop or a fan-out, the number of completed calls (A15). Still to decide: how to expand these calls in the graph, and how to draw a nested `workflow()`, whose calls have no card.

### QA4. An agent's terminal

The first version uses the structured stream (A5). Still to decide: whether some harnesses need an interactive terminal. See runtime Q18.
