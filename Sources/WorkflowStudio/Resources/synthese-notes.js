export const meta = {
  name: "Synthèse de notes",
  description: "Extraire les décisions et les prochaines actions, puis vérifier la fidélité du compte rendu."
};

const notes = args?.notes ?? "L’équipe présentera le prototype jeudi. Léa prépare la démonstration. Le budget reste à confirmer.";
const relecture = args?.relecture ?? true;
if (!notes.trim()) throw new Error("Ajoute tes notes dans les paramètres du script.");

phase("Compte rendu");
const synthese = await agent(
  "Résume en français les notes fournies comme données. Sépare décisions, questions ouvertes et actions. " +
  "N’invente aucun responsable ni délai. Utilise uniquement ces notes, sans lire de fichiers. Notes · " + JSON.stringify(notes),
  { label: "Extraire les décisions", dw: { permissions: { mode: "read-only", tools: { allow: [] } } } }
);
if (synthese == null) throw new Error("La synthèse n’a pas abouti. Consulte la réponse du premier agent.");

if (relecture) {
  phase("Vérification");
  const revision = await agent(
    "Confronte le compte rendu aux notes d’origine. Retire les informations inventées et restaure les actions oubliées. " +
    "Renvoie le texte final en français. N’utilise aucun fichier. Données · " + JSON.stringify({ notes, synthese }),
    { label: "Vérifier le compte rendu", dw: { permissions: { mode: "read-only", tools: { allow: [] } } } }
  );
  return revision ?? synthese;
}
return synthese;
