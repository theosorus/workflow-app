# Dynamic Workflow pour macOS

Application locale en SwiftUI pour créer, éditer et exécuter des workflows JavaScript avec `workflow-runtime`.

## Compiler et ouvrir

Prérequis macOS 14 ou ultérieur, les outils en ligne de commande Xcode et Node.js 22 ou ultérieur. Garde `workflow-app` et `workflow-runtime` côte à côte.

```sh
./scripts/build-app.sh
open "/Applications/Dynamic Workflow.app"
```

Le script installe l’app dans `/Applications` et remplace la version déjà installée, même ouverte : la nouvelle version sert au prochain lancement. `WORKFLOW_APP_OUTPUT_DIR` choisit un autre dossier. Le bundle est signé ad hoc pour un usage local.

L’app cherche `workflow-runtime/dist/cli.js` autour d’elle, puis dans le dossier du projet noté à la compilation, puis `dw` dans le PATH. Si tu déplaces le projet, recompile l’app ou sélectionne le CLI sous **Connexions → Moteur local**.

## Langue de l’interface

Le bouton **FR / EN** de la barre de titre bascule immédiatement toute l’interface, y compris les menus, les aides et les messages déjà reçus. Le choix est conservé dans `Library.json`. À la première ouverture, **Système** suit la première langue préférée du Mac : français ou anglais, avec repli sur le français pour toute autre langue. Les scripts, conversations et résultats existants ne sont jamais réécrits.

Chaque nouvel appel à `dw` reçoit `--lang fr` ou `--lang en`, jamais `system`. Les descripteurs publics `messageKey`, `params`, `origin`, `locale` et `localizedMessage` permettent de réafficher les messages runtime dans la langue courante sans interrompre un run. Le contrat commun est documenté dans `../workflow-runtime/docs/i18n.md` et la décision locale dans [docs/decisions.md](docs/decisions.md).

## Connecter un fournisseur

L’app utilise par défaut les sessions déjà ouvertes dans `claude`, `codex` et `opencode`. Ouvre **Connexions** (⌘,) pour enregistrer une clé, un endpoint ou un fournisseur de Claude Code, Codex ou OpenCode. Tu peux aussi utiliser la connexion déjà établie dans le harnais. Les clés et les secrets MCP sont stockés dans le Trousseau. Cet écran sert aussi à ajouter les skills et serveurs MCP réutilisables par les workflows. [Contrat et particularités des harnais](../workflow-runtime/docs/harness-profiles.md)

## Créer un workflow

1. Clique sur **+ Workflow** (⌘N) et décris ce que tes agents doivent faire. Nomme un harnais pour l’imposer à un rôle ou à tout le workflow, par exemple « Codex code, Claude Code relit ». Les logos sous le message montrent les harnais reconnus et en ajoutent un d’un clic.
2. Le bouton de gauche choisit qui écrit le script. Une nouvelle conversation reprend le dernier choix. **Cadrage** règle la taille, les clarifications et les contraintes.
3. Examine la proposition dans le graphe ou le JavaScript, demande des changements, puis clique sur **Créer le workflow**.

Clique sur les **logos de harnais** de la demande pour imposer ceux du workflow : le Builder ne peut utiliser qu’eux, et le runtime le vérifie sur chaque agent proposé.

Choisis le **dossier du projet** dans la demande, ou glisses-y un dossier : le Builder s’appuie sur sa structure sans lire le code, et chaque réponse indique ce qu’il a exploré. Le workflow créé travaille dans ce dossier.

**Modifier avec le Builder** repart du script ouvert. **Appliquer au script** ajoute alors la proposition aux modifications en cours et **Enregistrer** écrit le fichier.

## Lire et ajuster le graphe

Chaque carte porte le logo de son harnais, son accès et sa ligne dans le script. Un clic ouvre l’inspecteur, où le harnais se change avec les quatre tuiles. Un clic droit sur la carte fait la même chose immédiatement. Les expressions calculées restent éditables dans le code. Toute modification passe par le script.

## Lancer et suivre

1. **Lancer** (⌘R) ouvre la feuille avec les harnais du script, le dossier de travail, les paramètres et les limites. Si le script nomme des harnais alors que le workflow est en simulation, **Passer en réel** les autorise. **Simuler** teste le parcours sans fournisseur.
2. Sans modèle coché, chaque harnais utilise le modèle de sa propre configuration. L’onglet **Modèles** permet de restreindre le choix.
3. Les onglets séparent la construction du suivi : **Conception** (⌘1) édite le graphe, **Exécution** (⌘2) suit les runs, **Script** (⌘3) montre la source. Pendant un run, un bandeau de Conception mène à Exécution. Exécution commence par un encart (agents terminés sur le total prévu, durée, jetons, coût annoncé par les harnais, budget), puis montre le graphe lancé ou le tableau des agents. Un clic sur une étape ou une carte montre le déroulé de l’agent en direct ; **Retour**, Échap ou ⌘[ y ramènent. Une notification signale la fin si l’app est en arrière-plan.
4. Si un agent échoue, le bilan donne la cause et propose de se reconnecter, de le relancer ou de le confier à un autre harnais. Les réponses encore valides sont réutilisées.

L’accueil range les workflows selon leur dernier état. Les choix de lancement sont mémorisés par fichier. **⌘⇧N** crée un script à la main, **⌘O** en ajoute un et **⌘K** recherche partout. Retirer un workflow du tableau laisse son fichier sur disque.

Les connexions, la bibliothèque, les conversations et les journaux sont dans `~/Library/Application Support/Dynamic Workflow`. Les journaux peuvent contenir les entrées et résultats des agents.

## Vérifier les parcours

```sh
./scripts/smoke.sh
./.agents/skills/workflow-app-visual/scripts/feedback.sh
```

Le test d’intégration couvre notamment la découverte des modèles, la politique par workflow, le dialogue, la simulation et la reprise. Le test visuel exécute les actions de l’interface SwiftUI dans une fenêtre hors écran avec des données simulées et produit un rapport JSON et des PNG. La suite facultative `real` rejoue le parcours complet avec les vrais harnais de la machine et consomme des crédits.

[Audit UX](docs/ux-audit.md) · [Vision de l’interface](docs/vision-ui.md) · [Décisions](docs/decisions.md) · [Questions ouvertes](docs/open-questions.md)
