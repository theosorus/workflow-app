export const meta = {
  name: "Refonte de l’application et simplification des parcours de contribution",
  description: "Cartographier les écrans, comparer les parcours puis prioriser les améliorations et publier le bilan.",
};

phase("Audits spécialisés");
const audits = await parallel([
  () => agent("Vérifie les parcours d’ouverture, de création et d’import.", {
    label: "Audit UX et parcours de prise en main",
    model: "gpt-6.1-terra",
    dw: { executor: "codex" },
  }),
  () => agent("Évalue la direction artistique et le système de composants.", {
    label: "Audit de direction artistique",
    model: "gpt-6.1-terra",
    dw: { executor: "codex" },
  }),
  () => agent("Repère les composants répétés.", {
    label: "Audit architecture UI",
    model: "gpt-6.1-terra",
    dw: { executor: "codex" },
  }),
  () => agent("Contrôle le contraste et la navigation au clavier.", {
    label: "Audit accessibilité et qualité visuelle sur écran compact",
    model: "gpt-6.1-terra",
    dw: { executor: "codex" },
  }),
]);

phase("Dialogue de conception");
let projet = audits.join("\n");
for (let i = 0; i < 2; ++i) {
  projet = await agent("Priorise les corrections suivantes. " + projet, {
    label: "Architecte de l’expérience utilisateur",
    dw: { executor: "codex" },
  });
}
if (args?.redaction) {
  return agent("Prépare les notes de version. " + projet, { label: "Rédaction" });
}
return projet;
