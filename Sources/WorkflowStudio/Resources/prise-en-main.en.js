export const meta = {
  name: "Project onboarding",
  description: "Review the documentation and tests, then prepare a checklist for a new contributor.",
};

const sujet = args?.sujet ?? "A new contributor joining the project";

phase("Exploration");
const [documentation, tests] = await parallel([
  () => agent("Read the README. List the setup steps and prerequisites.", {
    label: "Review the documentation",
    dw: { permissions: { mode: "read-only", tools: { allow: ["read", "glob", "grep"] } } },
  }),
  () => agent("Find the test command and summarize the available checks.", {
    label: "Identify the tests",
    dw: { permissions: { mode: "read-only", tools: { allow: ["read", "glob", "grep"] } } },
  }),
]);

phase("Summary");
let checklist = await agent(
  "Prepare a checklist for " + sujet + " using these notes: " + JSON.stringify({ documentation, tests }),
  { label: "Write the checklist", dw: { permissions: { mode: "read-only" } } },
);

for (let tour = 0; tour < (args?.relectures ?? 1) && tour < 3; tour++) {
  checklist = await agent(
    "Review this checklist and clarify ambiguous steps: " + checklist,
    { label: "Check the checklist", dw: { permissions: { mode: "read-only" } } },
  );
}

return { sujet, checklist };
