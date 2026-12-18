export const meta = {
  name: "Refonte du parcours d’inscription",
  description: "Claude Code conçoit, Codex implémente, OpenCode relit.",
  phases: [{ title: "Cadrage" }, { title: "Réalisation" }, { title: "Revue" }],
};

const cible = args?.cible ?? "src/signup";

phase("Cadrage");
const plan = await agent("Lis le parcours actuel et propose un plan en étapes indépendantes.", {
  label: "Concevoir le nouveau parcours",
  dw: { executor: "claude-code", permissions: { mode: "read-only" } },
});

phase("Réalisation");
const lots = await parallel([
  () => agent("Implémente le formulaire. " + plan, { label: "Formulaire et validation", dw: { executor: "codex" } }),
  () => agent("Implémente les appels réseau. " + plan, { label: "Appels réseau et erreurs", dw: { executor: "codex" } }),
  () => agent("Écris les tests de bout en bout. " + plan, { label: "Tests de bout en bout", dw: { executor: "opencode" } }),
]);

phase("Revue");
let revue = await agent("Relis l’ensemble des changements sous " + cible, {
  label: "Relire les changements",
  dw: { executor: "claude-code", permissions: { mode: "read-only" } },
});
for (let tour = 0; tour < 2 && revue; tour++) {
  revue = await agent("Corrige les points relevés. " + revue, { label: "Corriger les retours", dw: { executor: "codex" } });
}

return { plan, lots, revue };
