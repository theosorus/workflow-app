# Dynamic Workflow pour macOS

Application locale en SwiftUI pour créer, éditer et exécuter des workflows JavaScript avec `workflow-runtime`.

## Compiler et ouvrir

Prérequis macOS 14 ou ultérieur, les outils en ligne de commande Xcode et Node.js 22 ou ultérieur. Garde `workflow-app` et `workflow-runtime` côte à côte.

```sh
./scripts/build-app.sh
open "dist/Dynamic Workflow.app"
```

L’app cherche `workflow-runtime/dist/cli.js` dans le projet, puis `dw` dans le PATH. Si tu déplaces le bundle, sélectionne le CLI sous **Connexions → Runtime local**. Le bundle est signé ad hoc pour un usage local.

## Connecter un fournisseur

Ouvre **Connexions** (⌘,) pour enregistrer une clé, un endpoint ou un fournisseur de Claude Code, Codex ou OpenCode. Tu peux aussi utiliser la connexion déjà établie dans le harnais. Les clés et les secrets MCP sont stockés dans le Trousseau. Cet écran sert aussi à ajouter les skills et serveurs MCP réutilisables par les workflows. [Contrat et particularités des harnais](../workflow-runtime/docs/harness-profiles.md)

## Configurer et lancer un workflow

1. Ouvre un script puis clique sur **Exécution → Harnais et modèles**. Choisis la connexion et coche les modèles à autoriser dans ce workflow. Sélectionne le modèle par défaut de chaque harnais et le harnais à utiliser au lancement.
2. Dans **Permissions**, fixe les règles d’accès et sélectionne les skills et serveurs MCP. Les écarts propres à un harnais apparaissent dans **Activité**.
3. Dans l’onglet **Exécution** des réglages, renseigne les arguments JSON, le dossier, le budget, la concurrence et le délai. Le budget de sortie bloque les tentatives suivantes au seuil. Les agents déjà lancés peuvent dépasser ce seuil.
4. Clique sur **Simuler** ou **Lancer**. En simulation, les agents produisent des réponses factices même si le script spécifie un harnais réel. L’activité affiche le harnais demandé. L’historique permet de consulter les résultats et de reprendre un run avec son mode d’origine.

Les choix d’exécution sont mémorisés par fichier dans la bibliothèque locale. Les réglages d’un workflow déjà enregistré sont migrés vers ce mode au premier chargement.

## Créer ou éditer un workflow

- **Builder** ouvre une conversation. **Itérer** repart du script sélectionné et reprend sa conversation si elle correspond encore à sa version. Clique sur le modèle affiché pour choisir un harnais, une connexion et un modèle dans son catalogue. Le Builder indique le modèle utilisé sur chaque réponse. Son choix est mémorisé dans la conversation.
- **Cadrage de la demande** permet de choisir la taille et les contraintes. Examine la proposition dans le graphe ou le JavaScript coloré. **Appliquer** ajoute le brouillon aux modifications du script ouvert. **Enregistrer** écrit ces modifications dans le fichier. **Nouveau fichier…** permet de sauvegarder la proposition séparément.
- Dans la bibliothèque, le graphe affiche les phases, branches et boucles repérables dans le code. **Adapter** cadre le graphe dans la largeur disponible. L’inspecteur modifie les options littérales. **Voir la ligne** ouvre le script coloré à l’emplacement de l’agent. Les expressions calculées restent éditables dans le code.
- **⌘N** ouvre une nouvelle conversation. **⌘⇧N** crée un script à la main. **⌘O** ajoute un workflow à la bibliothèque. Le menu contextuel retire une référence de la bibliothèque et laisse le fichier sur disque.

Les connexions, la bibliothèque, les conversations et les journaux sont dans `~/Library/Application Support/Dynamic Workflow`. Les journaux peuvent contenir les entrées et résultats des agents.

## Vérifier les parcours

```sh
./scripts/smoke.sh
./.agents/skills/workflow-app-visual/scripts/feedback.sh
```

Le test d’intégration couvre notamment la découverte des modèles, la politique par workflow, le dialogue, la simulation et la reprise. Le test visuel exécute les actions de l’interface SwiftUI dans une fenêtre hors écran avec des données simulées et produit un rapport JSON et des PNG.

[Audit UX](docs/ux-audit.md) · [Vision de l’interface](docs/vision-ui.md) · [Décisions](docs/decisions.md) · [Questions ouvertes](docs/open-questions.md)
