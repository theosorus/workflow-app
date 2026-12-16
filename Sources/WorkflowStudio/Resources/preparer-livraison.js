export const meta = {
  name: "Préparation d’une livraison",
  description: "Recenser les changements, établir une liste de contrôle et rédiger une note de version."
};

const version = args?.version ?? "Prochaine version";
const destinataires = args?.destinataires ?? "Utilisateurs du produit";

phase("Changements");
const bilan = await agent(
  "Examine le projet ouvert, les changements locaux et les notes de version disponibles pour " + version + ". " +
  "Relève les évolutions visibles, les régressions possibles et les points à confirmer. Cite tes sources. " +
  "Ne modifie pas les fichiers et ne publie rien.",
  { label: "Recenser les changements", dw: { permissions: { mode: "read-only" } } }
);
if (bilan == null) throw new Error("Le relevé des changements a échoué. Vérifie le dossier du projet.");

phase("Préparation");
const [controles, note] = await parallel([
  () => agent(
    "À partir du bilan, prépare une checklist de livraison avec un critère de réussite par contrôle. " +
    "Distingue clairement les tests déjà réalisés des tests proposés. Ne lance aucun déploiement. Bilan · " + bilan,
    { label: "Établir les contrôles", dw: { permissions: { mode: "read-only" } } }
  ),
  () => agent(
    "Rédige en français une courte note de version destinée au public indiqué. Utilise uniquement les changements " +
    "confirmés par le bilan. Ne publie rien. Données · " + JSON.stringify({ version, destinataires, bilan }),
    { label: "Rédiger la note de version", dw: { permissions: { mode: "read-only" } } }
  ),
]);

return { version, controles, note };
