export const meta = {
  name: "Notes summary",
  description: "Extract decisions and next actions, then verify that the summary is faithful."
};

const notes = args?.notes ?? "The team will present the prototype on Thursday. Léa is preparing the demo. The budget still needs confirmation.";
const relecture = args?.relecture ?? true;
if (!notes.trim()) throw new Error("Add your notes in the script parameters.");

phase("Summary");
const synthese = await agent(
  "Summarize in English the notes supplied as data. Separate decisions, open questions and actions. " +
  "Do not invent owners or deadlines. Use only these notes, without reading files. Notes · " + JSON.stringify(notes),
  { label: "Extract decisions", dw: { permissions: { mode: "read-only", tools: { allow: [] } } } }
);
if (synthese == null) throw new Error("The summary failed. Inspect the first agent’s response.");

if (relecture) {
  phase("Verification");
  const revision = await agent(
    "Compare the summary with the original notes. Remove invented information and restore forgotten actions. " +
    "Return the final text in English. Do not use any files. Data · " + JSON.stringify({ notes, synthese }),
    { label: "Check the summary", dw: { permissions: { mode: "read-only", tools: { allow: [] } } } }
  );
  return revision ?? synthese;
}
return synthese;
