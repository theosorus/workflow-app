export const meta = {
  name: "Release preparation",
  description: "Inventory changes, establish a checklist and write release notes."
};

const version = args?.version ?? "Next release";
const destinataires = args?.destinataires ?? "Product users";

phase("Changes");
const bilan = await agent(
  "Examine the open project, local changes and available release notes for " + version + ". " +
  "Identify visible improvements, possible regressions and points to confirm. Cite your sources. " +
  "Do not modify files or publish anything.",
  { label: "Inventory changes", dw: { permissions: { mode: "read-only" } } }
);
if (bilan == null) throw new Error("The change inventory failed. Check the project folder.");

phase("Preparation");
const [controles, note] = await parallel([
  () => agent(
    "Using the inventory, prepare a release checklist with a success criterion for each check. " +
    "Clearly distinguish tests already performed from proposed tests. Do not start a deployment. Inventory · " + bilan,
    { label: "Establish checks", dw: { permissions: { mode: "read-only" } } }
  ),
  () => agent(
    "Write in English a short release note for the indicated audience. Use only changes " +
    "confirmed by the inventory. Do not publish anything. Data · " + JSON.stringify({ version, destinataires, bilan }),
    { label: "Write the release note", dw: { permissions: { mode: "read-only" } } }
  ),
]);

return { version, controles, note };
