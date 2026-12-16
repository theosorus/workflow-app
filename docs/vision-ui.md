# Ce que l'app doit permettre

Source : notes de cadrage du 2026-12-15. Les points "plus tard" ne sont pas dans la première version.

## Configurer

- Enregistrer dans l’app les connexions, les clés API, les endpoints et les définitions de skills et de serveurs MCP.
- Découvrir les modèles associés à une connexion. Cocher les modèles autorisés et choisir les harnais, leurs connexions et leurs valeurs par défaut pour chaque workflow.
- Sélectionner les skills et les serveurs MCP utilisés par workflow. Régler ses permissions et voir dans Activité les écarts propres à chaque harnais.
- Fixer les arguments et les budgets du workflow.

## Créer un workflow

- À la main, ou avec le builder : un agent dédié, doté d'un skill d'écriture de workflows, avec le modèle de son choix.
- Préciser le besoin dès le départ par des cases à cocher, dont "pose-moi des questions pour clarifier le besoin".
- Choisir la directive de taille : `unrestricted`, `small`, `medium`, `large`.
- Plus tard : un avis sur la pertinence d'un workflow pour la tâche (decision model).

## Visualiser et éditer

C'est la partie la plus importante de l'app.

- Une fois le script créé, une vue graphique des agents, de leurs interactions, des boucles et des phases.
- Un clic sur un agent montre tous ses paramètres : prompt, paramètres d'entrée, modèle, harnais, outils autorisés, schema, skills.
- Ces paramètres se modifient à la volée dans l'interface, et le script JS est mis à jour en conséquence.

## Lancer et suivre

- Lancer un workflow avec ses `args`.
- Pendant un run, cliquer sur un agent pour accéder à son terminal (ou à son flux d'activité).
- Suivre la consommation du budget.

## Bibliothèque

- Sauvegarder un workflow et retrouver tous ceux qu'on a sauvegardés.

## Plus tard

- Comparer des workflows.
- Juges exposés en MCP pour évaluer des workflows sur des critères précis, et boucles qui optimisent une fonction de coût.
