# Dynamic Workflow pour macOS

Application locale en SwiftUI pour ouvrir, éditer et exécuter les workflows JavaScript de `workflow-runtime`.

## Compiler et ouvrir

Prérequis macOS 14 ou ultérieur, les outils en ligne de commande Xcode et Node.js 22 ou ultérieur. Garde `workflow-app` et `workflow-runtime` côte à côte.

Depuis ce dépôt, compile puis ouvre le bundle.

```sh
./scripts/build-app.sh
open "dist/Dynamic Workflow.app"
```

L’app détecte `dw` dans le PATH ou `workflow-runtime/dist/cli.js` dans le projet. Si tu déplaces le bundle, indique l’exécutable dans **Réglages du runtime**. La compilation produit un bundle signé ad hoc pour un usage local.

## Premier workflow

1. Ouvre **Prise en main d’un projet** dans la bibliothèque. Le graphe montre les phases, les agents, le parallélisme et la boucle présents dans le script.
2. Sélectionne **Relire la documentation**. Modifie le prompt ou les options JavaScript dans l’inspecteur, puis clique sur **Appliquer au script**. L’onglet **Script** permet aussi de modifier la logique de contrôle. Enregistre avec ⌘S.
3. Clique sur **Lancer** et garde le harnais **Simulation**. Des arguments comme `{"relectures":2}` changent le nombre d’appels dans la boucle. Sélectionne un agent dans **Activité** ou ouvre le résultat depuis **Historique**.
4. Crée un workflow avec ⌘N ou ouvre un script existant avec ⌘O. La bibliothèque retrouve les fichiers à leur emplacement d’origine.

Pour une exécution réelle, sélectionne Claude Code, Codex ou OpenCode, indique les modèles autorisés et choisis le dossier de travail. Les identifiants de modèle, le budget de jetons de sortie et les limites de concurrence sont transmis à `dw`. Le runtime utilise la configuration et l’authentification locales des harnais. L’activité affiche les écarts de permissions remontés par le runtime.

## Périmètre

- Le graphe représente les appels et structures repérables dans le code. L’activité montre les appels effectivement exécutés, y compris ceux produits par une branche ou une boucle dynamique.
- Dans l’inspecteur, les prompts littéraux sont modifiables directement. Les prompts calculés et la logique de contrôle s’éditent dans le script. Les options de l’agent restent une expression JavaScript, y compris les modèles, schémas et permissions.
- Le builder IA, la configuration des clés, endpoints, skills et serveurs MCP dans l’interface, ainsi que la reprise de runs depuis l’app, restent à intégrer.
- La bibliothèque et les journaux de l’app sont dans `~/Library/Application Support/Dynamic Workflow`.

## Tests

```sh
./scripts/smoke.sh
```

Le test d’intégration utilise le runtime voisin compilé et simule un run complet, de la modification du prompt à la consultation du journal.

[Vision de l’interface](docs/vision-ui.md) · [Décisions](docs/decisions.md) · [Questions ouvertes](docs/open-questions.md)
