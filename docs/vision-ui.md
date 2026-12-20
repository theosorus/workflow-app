# What the app must allow

Source: scoping notes from 2026-12-15. The "later" items are not in the first version.

## Configure

- Register in the app the connections, API keys, endpoints and the definitions of skills and MCP servers.
- Discover the models associated with a connection. Tick the allowed models and choose the harnesses, their connections and their defaults for each workflow.
- Select the skills and MCP servers used per workflow. Set its permissions and see in Activity the gaps specific to each harness.
- Set the workflow's arguments and budgets.

## Create a workflow

- By hand, or with the builder: a dedicated agent, equipped with a workflow-writing skill, with the model of your choice.
- Specify the need up front with checkboxes, including "ask me questions to clarify the need".
- Choose the size directive: `unrestricted`, `small`, `medium`, `large`.
- Later: an opinion on how relevant a workflow is for the task (decision model).

## Visualize and edit

This is the most important part of the app.

- Once the script is created, a graphical view of the agents, their interactions, loops and phases.
- A click on an agent shows all its parameters: prompt, input parameters, model, harness, allowed tools, schema, skills.
- These parameters can be edited on the fly in the interface, and the JS script is updated accordingly.

## Run and follow

- Run a workflow with its `args`.
- During a run, click an agent to reach its terminal (or its activity stream).
- Follow budget consumption.

## Library

- Save a workflow and find all the ones you have saved.

## Later

- Compare workflows.
- Judges exposed over MCP to evaluate workflows on specific criteria, and loops that optimize a cost function.
