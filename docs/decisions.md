# Décisions propres à l'app

Les décisions transverses (runtime, format, harnais) sont dans le repo `workflow-runtime`, `docs/decisions.md`. Celles-ci les appliquent côté app.

## A1. App Mac, en local

2026-12-15. Le client principal est une app Mac qui tourne en local (D12 côté runtime).

## A2. Cliente du runtime, construite après lui

2026-12-15. Repo séparé, construit une fois l'interface publique du runtime disponible. Aucun import de son code interne (D3 côté runtime).

## A3. Le script JS est la source de vérité

2026-12-15. L'interface lit et modifie le script ; elle ne garde pas sa propre version d'un workflow (D10 côté runtime).

## A4. Priorité au visuel

2026-12-15. L'essentiel de l'effort de l'app porte sur la vue graphique des workflows et l'édition des agents depuis cette vue.

## A5. Première version en SwiftUI

2026-12-16. SwiftUI et Swift Package Manager produisent le bundle macOS local. Le graphe utilise une disposition statique et l’activité des agents passe par les événements NDJSON de `dw`.

## A6. Analyse du script par le CLI

2026-12-16. `dw graph` fournit un graphe statique et les plages des arguments d’agent. L’inspecteur remplace ces plages dans le script. Les expressions de prompt calculées se modifient dans l’onglet Script. L’édition structurelle de JavaScript reste une question ouverte.

## A7. Profils locaux et réglages par workflow

2026-12-16. L’app conserve les fournisseurs et les règles d’autorisation par harnais. Le Trousseau conserve les clés et les secrets MCP. `dw` reçoit au lancement les profils des harnais sélectionnés. Les arguments et limites peuvent être mémorisés par workflow, et les paramètres de lancement accompagnent la référence locale à un run pour permettre la reprise.

## A8. Conversation et proposition du builder

2026-12-16. Le builder passe par `dw builder`. L’app conserve les conversations, présente la proposition validée en graphe et laisse l’utilisateur choisir de l’appliquer ou de créer un fichier. Le cadrage couvre la taille, les questions de clarification, les entrées paramétrables, l’étape de vérification et la lecture seule.

## A9. Connexions partagées et politique par workflow

2026-12-16. Cette décision affine A7. Les clés, endpoints, fournisseurs et définitions de ressources sont partagés dans l’app. Chaque workflow mémorise sa connexion par harnais, les modèles cochés, les permissions, les ressources et le harnais de lancement dans la bibliothèque locale. `dw models` découvre les modèles disponibles pour la connexion sélectionnée. Cocher un modèle autorise son utilisation sans modifier le mode Simulation. Les réglages déjà mémorisés d’un workflow sont migrés au premier chargement.

## A10. Modèle et provenance de la conversation

2026-12-16. Le choix d’auteur appartient à la conversation du Builder. Chaque réponse conserve le harnais et l’identifiant du modèle qui l’a produite. Le modèle d’auteur et les modèles autorisés pour exécuter le workflow ont des réglages distincts.

## A11. Lancement d’une proposition et réponses au Builder

2026-12-16. Le Builder affecte son harnais aux agents dont le script laisse le choix ouvert. À l’enregistrement, il initialise la connexion et le modèle d’exécution quand le workflow n’en a pas encore choisi pour ce harnais. La feuille de lancement affiche ce choix et propose une simulation ponctuelle qui conserve les réglages du workflow. Les clarifications présentent des choix cliquables et acceptent aussi une réponse libre.

## A12. Tableau, panneau encadré et couleurs d’état

2026-12-17. L’interface s’inspire d’Orchestrator, à la demande de l’utilisateur. L’accueil est un tableau avec une carte par workflow, rangée selon son dernier état (en cours, à toi de jouer, prêt à lancer, terminé). Une exécution en cours affiche le même tableau pour ses agents. Les surfaces sont neutres, l’action principale est blanche et une seule couleur désigne un état. Le rouge est réservé à ce qui attend l’utilisateur.

## A13. Les harnais se reconnaissent à leur vrai logo

2026-12-17. Les cartes d’agents, le graphe, l’inspecteur, l’historique et le lancement utilisent les logos de Claude Code, Codex et OpenCode. Leurs tracés viennent de `@lobehub/icons-static-svg` 1.107.0 (licence MIT) et sont embarqués dans `HarnessLogo.swift`, sans dépendance. La teinte du harnais reste discrète pour laisser la couleur aux états.

## A14. Un harnais demandé suffit pour lancer

2026-12-17. Cette décision affine A9, A10 et A11.

- Nommer un harnais dans la demande, ou le choisir sur une carte, l’autorise dans le workflow. Le lancement reste un clic explicite.
- Sans modèle coché, un harnais utilise le modèle réglé dans sa propre configuration. Cocher des modèles restreint le choix. Une connexion avec un endpoint personnalisé demande toujours un modèle, car elle n’a pas de défaut.
- Une nouvelle conversation reprend le dernier modèle utilisé avec le Builder.
- Le dossier de travail proposé est celui que la demande mentionne, sinon le dernier projet utilisé.

Raison : « que des harnais Codex » produisait un workflow resté en simulation, sans modèle coché, qui échouait au lancement.

## A15. Suivi sur le graphe et relance ciblée

2026-12-17. Les événements de `dw` désignent le nœud du graphe dont vient chaque appel. Le graphe affiche donc l’avancement sur les cartes du script, tant que le script ouvert est celui qui a été lancé. Un agent en échec peut être relancé tel quel ou confié à un autre harnais. Ce choix modifie le script, puis passe par la reprise de `dw`. La case « Garder les réponses des agents en lecture seule » correspond à `--trust-read-only`. Elle est cochée quand la reprise part d’un agent en échec, et décochée depuis l’historique.

## A16. Lire les résultats comme des documents

2026-12-17. Les réponses des agents sont mises en forme (titres, listes, tableaux, code) dans le bilan comme dans les champs d’un résultat structuré. Les champs suivent l’ordre du script. La destination d’un lien est toujours affichée. Les limites de permissions restent visibles après le résultat et dans le détail de chaque agent. Un diff garde ses lignes et ses signes, en couleur.

« Appliquer » dans l’inspecteur d’un agent reporte ses modifications dans le script et enregistre le fichier dans le même geste (commit 7fc43a4). « Enregistrer » ne reste proposé que pour une modification faite ailleurs, par exemple dans l’éditeur JavaScript.

Les fichiers modifiés précèdent le résultat, avec un accès au Finder. L’app ne liste que les éditions confirmées par l’outil de l’agent. Une commande shell peut modifier d’autres fichiers : la liste ne remplace pas `git diff`. Les copies isolées (`worktree`) qui contiennent des changements sont listées à part, car leur contenu n’est pas dans le dossier de travail.

## A17. Le Builder travaille sur un dossier de projet

2026-12-18. Le Builder reçoit le dossier du projet (`dw builder --cwd`) pour concevoir un workflow adapté. Il voit la carte du projet préparée par le runtime (arborescence, instructions, commandes, état Git) et peut en explorer la structure. Il ne lit pas le code : diagnostiquer revient au workflow. On choisit le dossier dans la demande : menu, dossiers récents avec leur dossier parent, ou glisser-déposer d’un dossier ou d’un de ses fichiers. Chaque réponse indique ce que le Builder a exploré (« Structure explorée »). Un dossier disparu bloque l’envoi avec une explication. Le workflow créé reprend ce dossier comme dossier de travail.

Raison : sans le dossier, le Builder concevait le workflow à l’aveugle. Avec la lecture du code, il diagnostiquait à la place du workflow et figeait ses hypothèses dans les consignes.

## A18. Les boutons de harnais imposent une règle vérifiée

2026-12-18. Un clic sur un logo de harnais dans la demande l’impose au workflow, un second clic le retire. Le choix est mémorisé dans la conversation et envoyé à part du texte (`allowedHarnesses`). Le runtime le donne au Builder, puis vérifie chaque agent du script proposé et fait corriger les écarts. Ta bulle de message indique les harnais imposés. Nommer un harnais dans le texte reste possible pour un rôle précis, mais ce n’est qu’une indication.

Raison : une phrase ajoutée au texte (« Avec OpenCode : … ») restait une suggestion que le modèle pouvait ignorer, et rien ne vérifiait la proposition.

## A19. Un modèle refusé se remplace, il ne se reconnecte pas

2026-12-18. Quand un fournisseur refuse un modèle (abonnement, accès), l’erreur le dit et ne propose pas de se reconnecter. La relance propose « avec <modèle du workflow> », qui retire le modèle écrit dans les agents en échec puis reprend le run. Les cartes OpenCode montrent le fournisseur (« openrouter · mistral-5-flash »), car le même modèle peut passer par un fournisseur et être refusé par un autre. Le Builder reçoit son propre modèle comme modèle par défaut de son harnais.

Raison : le Builder avait écrit `mistral/mistral-5-flash` au lieu de `openrouter/mistralai/mistral-5-flash`. L’app conseillait alors de se reconnecter, et la relance refaisait le même appel.

## A20. Un worktree hors d’un dépôt Git est signalé avant le lancement

2026-12-18. Si un agent du script travaille dans un worktree (`isolation: "worktree"`) et que le dossier de travail n’est pas dans un dépôt Git, la feuille de lancement le signale avant le run. L’erreur `WORKTREE` d’un agent est expliquée en français, avec quoi faire.

## A21. Les animations ne coûtent rien au fil principal

2026-12-18. L’indicateur « en cours » est animé par Core Animation, dans le serveur d’affichage, et non par une `TimelineView` SwiftUI. Les horloges périodiques partagent la même origine (`Date.wholeSeconds`) : plusieurs chronomètres déclenchent une seule mise à jour par seconde.

Raison : mesuré pendant un run, chaque indicateur faisait recalculer et remettre en page toute la fenêtre dix fois par seconde. L’app occupait un cœur entier (environ 100 % de CPU) tant qu’un run tournait, quel que soit l’écran. Après correction : environ 0,5 %.

## A22. Construire et suivre dans deux onglets distincts

2026-12-18. Les onglets du workflow sont, dans l’ordre, Conception, Exécution et Script. Conception sert à éditer le graphe, sans état de run sur les cartes ; pendant un run, un bandeau y mène à Exécution. Exécution montre un encart de suivi (agents terminés sur le total prévu avec ceux en cours, en échec et à venir, durée, jetons d’entrée, de sortie et de cache, coût annoncé par les harnais, budget consommé), puis, au choix mémorisé dans la bibliothèque, le graphe lancé ou le tableau des agents. Sur le graphe, une étape ouvre son agent ou la liste de ses agents dans un panneau ; après le run, ce panneau montre le bilan. Le détail d’un agent a un bouton Retour (Échap) et le bouton de la barre de titre (⌘[) quitte d’abord l’agent avant de quitter le workflow.

Raison : sur le graphe, un clic pendant un run ouvrait l’inspecteur d’édition au lieu des outils de l’agent, et revenir du détail d’un agent demandait de trouver « Tableau des agents » dans la liste. Comme dans n8n, l’édition et le suivi d’exécution ont chacun leur espace. Le script, moins utilisé au quotidien, passe en dernier.

## A23. Langue de l’interface et descripteurs publics

2026-12-18. L’app propose français et anglais avec un bouton FR / EN visible. La préférence `system`, `fr` ou `en` est conservée dans `Library.json` ; une archive sans préférence utilise `system`. `system` lit uniquement la première langue préférée du Mac : base `fr` ou `en`, sinon repli `fr`. La bascule est immédiate dans les vues, menus, aides, labels d’accessibilité, nombres, dates et pluriels, sans réécrire les scripts, conversations ou résultats utilisateur.

Chaque processus `dw` reçoit `--lang fr|en`, jamais `system`, y compris les appels depuis les réglages. `DW_LANG` est retiré de l’environnement transmis. Les descripteurs publics optionnels `code`, `messageKey`, `params`, `origin`, `locale` et `localizedMessage` sont conservés dans les états et reçus. Leur rendu suit la langue courante de l’app, puis le français, puis le texte d’origine explicitement identifié ; un run en cours n’est ni arrêté ni relancé. Les textes `harness`, `script` et `user` ne sont jamais pseudo-traduits. L’app et le runtime communiquent uniquement par le CLI et les enveloppes JSON/NDJSON versionnées, sans import de code interne.


## A24. Traces envoyées à Phoenix, réglées dans Connexions

2026-12-20. Connexions > Moteur local propose « Envoyer les traces » et une adresse, `http://127.0.0.1:6006` par défaut (Phoenix installé sur le Mac). Activé, chaque processus `dw` reçoit `DW_TRACES_ENDPOINT` ; désactivé, la variable est retirée même si l’app l’a héritée. Chaque tour du Builder reçoit aussi `DW_TRACES_SESSION`, l’id de la conversation, pour que Phoenix regroupe ses tours. « Ouvrir les traces » ouvre l’adresse dans le navigateur, depuis le réglage ou la recherche (⌘K). Les réglages restent lisibles par les versions précédentes : les deux champs sont optionnels.

Raison : relire tous les appels, Builder compris, dans un outil fait pour ça. Le runtime produit les traces (D25 du runtime) ; l’app ne fait que choisir l’adresse.

## A25. App installée dans /Applications

2026-12-20. `scripts/build-app.sh` installe l’app dans `/Applications` au lieu de `dist/`, par le même échange atomique qu’avant : une version ouverte continue de tourner et le lancement suivant ouvre la nouvelle. `WORKFLOW_APP_OUTPUT_DIR` choisit un autre dossier. Le script note dans `Info.plist` (clé `DWWorkspace`) le dossier qui contient `workflow-runtime`. L’app y cherche `workflow-runtime/dist/cli.js` après son propre emplacement et le dossier courant, avant `dw` dans le PATH. Un chemin choisi dans Connexions reste prioritaire.

Raison : l’utilisateur veut l’app dans son dossier Applications, mise à jour à chaque compilation. Sans le dossier noté, l’app installée hors du projet ne trouvait plus le moteur, car `dw` n’est pas dans le PATH.
