# workflow-app

App Mac de création et de pilotage de dynamic workflows. Le contexte d'ensemble (vision, décisions, format Claude Code) est dans le repo `workflow-runtime`, dossier `docs/` (en local : `../workflow-runtime/docs/`). Le lire avant toute décision d'architecture.

## Statut

Première version locale en SwiftUI et Swift Package Manager. L'application utilise les commandes et événements de `dw`. Les décisions de cette version sont dans `docs/decisions.md`.

## Règles du projet

1. L'app est un client du runtime parmi d'autres. Elle passe uniquement par son interface publique (CLI, API locale, flux d'événements) et n'importe jamais son code interne.
2. L'app n'exécute pas de workflow elle-même : tout run passe par le runtime.
3. Le script JS est la source de vérité d'un workflow. Toute modification faite dans l'interface (prompt, modèle, harnais, outils d'un agent) se traduit en modification du script.
4. Le gros du travail de ce repo est la partie graphique : agents, interactions, boucles et phases doivent se lire visuellement, pas dans une suite de formulaires.
5. Si l'app a besoin d'une capacité absente du runtime, elle s'ajoute dans le runtime, pas dans l'app.
6. Les trous de permissions signalés par le runtime (ce qu'un harnais ne sait pas appliquer) sont visibles dans l'interface.

## Où est quoi

- `docs/vision-ui.md` : fonctionnalités attendues
- `docs/decisions.md` : décisions propres à l'app
- `docs/open-questions.md` : choix ouverts côté UI

Quand une question est tranchée avec l'utilisateur : la retirer de `open-questions.md` et l'ajouter à `decisions.md` avec la date et la raison.

## Commits

Un commit = une seule modification cohérente (une fonctionnalité, un correctif, un refactor). Jamais de commit fourre-tout.

1. Avant de committer, lire `git status` et `git diff`. S'il y a plusieurs changements indépendants dans l'arbre de travail, les séparer en autant de commits.
2. Indexer explicitement les fichiers du commit (`git add <fichiers>`), jamais `git add .` ni `git add -A`. Si un fichier mêle deux changements, utiliser `git add -p`.
3. Découpe type, dans cet ordre quand elles coexistent : refactor préparatoire, modèle ou logique, vue SwiftUI, intégration runtime, docs et décisions, scripts de l'agent visuel. Une feature qui touche plusieurs couches peut former un seul commit si les couches ne sont pas utiles séparément.
4. Chaque commit doit compiler (`swift build`). Ne pas committer un état cassé en attendant le commit suivant.
5. Committer au fil de l'eau, dès qu'une unité est terminée, sans attendre la fin de la tâche.
6. Message en anglais, à l'impératif, une ligne de sujet décrivant l'effet visible ou la raison (par exemple « Let the Builder force harnesses by clicking their logo »). Si le pourquoi n'est pas évident, l'ajouter dans le corps du message. L'historique existant est en français, mais les nouveaux commits sont en anglais.
7. Pas de signature d'agent dans le message (ni `Co-Authored-By`, ni mention de Claude ou d'Anthropic) : le commit est signé par le propriétaire du repo seul.
8. Ne pas inclure dans un commit des modifications préexistantes sans rapport avec la tâche en cours : les laisser hors de l'index.

## Langue

Docs et échanges en français, identifiants de code et messages de commit en anglais.
