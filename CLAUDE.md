# workflow-app

App Mac de création et de pilotage de dynamic workflows. Le contexte d'ensemble (vision, décisions, format Claude Code) est dans le repo `workflow-runtime`, dossier `docs/` (en local : `../workflow-runtime/docs/`). Le lire avant toute décision d'architecture.

## Statut

Phase de cadrage : pas de code, pas de stack choisie. Le runtime est construit d'abord. Avant d'écrire du code, de créer un projet ou d'ajouter une dépendance, vérifier que la question correspondante est tranchée dans `docs/decisions.md`. Sinon, la poser à l'utilisateur.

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

## Langue

Docs et échanges en français, identifiants de code en anglais.
