export const meta = {
  name: "User journey audit",
  description: "Combine a user journey review and an accessibility review, then prioritize fixes."
};

const parcours = args?.parcours ?? "First use of the application";
const publicCible = args?.publicCible ?? "Someone discovering the product";
const contexte = JSON.stringify({ parcours, publicCible });

phase("Observation");
const [usage, accessibilite] = await parallel([
  () => agent(
    "In the open project, follow the journey described at the end of this message. Examine the screens and their transitions in the code. " +
    "Describe the required actions, dead ends and error states. Cite files and state what you could not observe. " +
    "Do not modify any files. User context · " + contexte,
    { label: "Examine the journey", dw: { permissions: { mode: "read-only" } } }
  ),
  () => agent(
    "In the open project, check labels, keyboard navigation, error feedback and readability at small sizes. " +
    "Base every finding on a specific view or file. Distinguish completed checks from manual tests still needed. " +
    "Do not modify any files. User context · " + contexte,
    { label: "Check accessibility", dw: { permissions: { mode: "read-only" } } }
  ),
]);

phase("Priorities");
if (usage == null && accessibilite == null) throw new Error("Both reviews failed. Inspect the agent calls.");
return await agent(
  "Write in English a list of fixes sorted by impact. For each one, give the symptom, evidence, fix " +
  "and a verification test. Flag missing information. Do not make any changes. Review notes · " +
  JSON.stringify({ usage, accessibilite }),
  { label: "Prioritize fixes", dw: { permissions: { mode: "read-only" } } }
);
