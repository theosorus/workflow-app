export const meta = {
  name: "Prise en main d’un projet",
  description: "Relire la documentation et les tests, puis préparer une checklist pour l’arrivée d’un contributeur.",
};

const sujet = args?.sujet ?? "L’arrivée d’un nouveau contributeur";

phase("Exploration");
const [documentation, tests] = await parallel([
  () => agent("Relis le README. Liste les étapes de démarrage et les prérequis.", {
    label: "Relire la documentation",
    dw: { permissions: { mode: "read-only", tools: { allow: ["read", "glob", "grep"] } } },
  }),
  () => agent("Repère la commande de test et résume les contrôles disponibles.", {
    label: "Relever les tests",
    dw: { permissions: { mode: "read-only", tools: { allow: ["read", "glob", "grep"] } } },
  }),
]);

phase("Synthèse");
let checklist = await agent(
  "Prépare une checklist pour " + sujet + " à partir de ces notes : " + JSON.stringify({ documentation, tests }),
  { label: "Rédiger la checklist", dw: { permissions: { mode: "read-only" } } },
);

for (let tour = 0; tour < (args?.relectures ?? 1) && tour < 3; tour++) {
  checklist = await agent(
    "Relis cette checklist et clarifie les étapes ambiguës : " + checklist,
    { label: "Vérifier la checklist", dw: { permissions: { mode: "read-only" } } },
  );
}

return { sujet, checklist };
