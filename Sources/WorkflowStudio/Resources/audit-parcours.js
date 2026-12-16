export const meta = {
  name: "Audit d’un parcours",
  description: "Croiser une revue du parcours utilisateur et une revue d’accessibilité, puis prioriser les corrections."
};

const parcours = args?.parcours ?? "Première utilisation de l’application";
const publicCible = args?.publicCible ?? "Une personne qui découvre le produit";
const contexte = JSON.stringify({ parcours, publicCible });

phase("Observation");
const [usage, accessibilite] = await parallel([
  () => agent(
    "Dans le projet ouvert, suis le parcours décrit en fin de message. Examine les écrans et leurs transitions dans le code. " +
    "Décris les actions nécessaires, les impasses et les états d’erreur. Cite les fichiers et indique ce que tu n’as pas pu observer. " +
    "Ne modifie aucun fichier. Contexte utilisateur · " + contexte,
    { label: "Examiner le parcours", dw: { permissions: { mode: "read-only" } } }
  ),
  () => agent(
    "Dans le projet ouvert, vérifie les libellés, la navigation au clavier, les retours d’erreur et la lecture à petite taille. " +
    "Appuie chaque constat sur une vue ou un fichier précis. Distingue les vérifications réalisées des essais manuels à prévoir. " +
    "Ne modifie aucun fichier. Contexte utilisateur · " + contexte,
    { label: "Vérifier l’accessibilité", dw: { permissions: { mode: "read-only" } } }
  ),
]);

phase("Priorités");
if (usage == null && accessibilite == null) throw new Error("Les deux revues ont échoué. Consulte les appels des agents.");
return await agent(
  "Rédige en français une liste de corrections triées par impact. Donne pour chacune le symptôme, la preuve, la correction " +
  "et un test de vérification. Signale les informations manquantes. N’effectue aucune modification. Notes de revue · " +
  JSON.stringify({ usage, accessibilite }),
  { label: "Prioriser les corrections", dw: { permissions: { mode: "read-only" } } }
);
