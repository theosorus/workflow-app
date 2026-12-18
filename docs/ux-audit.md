# Audit UX

## Version 0.4, avec de vrais agents

2026-12-17. Parcours complets sur un petit projet, du message au Builder jusqu’au résultat, avec Claude Code et OpenCode. La clé Codex de la machine était refusée, ce qui a permis d’observer ce cas. Les données enregistrées de l’app ont aussi servi de point de départ.

| Parcours | Friction observée | Correction |
| --- | --- | --- |
| Imposer un harnais | « Que des harnais Codex » a produit `dw.harness`, refusé seulement à l’exécution. Trois runs sans agent ni explication. | Alias et contrôle au chargement dans `dw`, correction automatique par le Builder, cause affichée dans l’historique. |
| Lancer | Le workflow créé restait en simulation et demandait de cocher des modèles harnais par harnais. | Harnais du script autorisés à la création, modèle réglé dans le harnais par défaut. |
| Choisir le dossier | Le dossier de l’app était proposé à chaque création. | Dossier cité dans la demande, sinon dernier projet utilisé. |
| Suivre | Aucun lien entre les appels et le graphe. Un fournisseur en attente ressemblait à un agent au travail. | État sur les cartes, tableau des agents, attente signalée en orange. |
| Lire le résultat | Tableaux Markdown en texte brut, champs triés par ordre alphabétique, bandeau de permissions avant la réponse. | Mise en forme complète, ordre du script, permissions après le résultat. |
| Récupérer d’un échec | Message d’API brut. La reprise relançait tous les agents. | Cause et action en clair, relance sur un autre harnais, réponses valides conservées. |

## Version 0.3

Le parcours de référence est la création ou l’itération d’un workflow, sa préparation avec une connexion existante, sa simulation et la consultation du résultat. L’audit a utilisé les vues SwiftUI réelles à 940 × 570 et à 1200 × 780, avec des bibliothèques temporaires.

| Parcours | Friction observée | Correction et vérification |
| --- | --- | --- |
| Ouvrir ou réviser un script | Le JavaScript monocolore rendait les chaînes et les appels difficiles à distinguer. Le lien de l’inspecteur ouvrait l’éditeur en haut du fichier. | Éditeur natif coloré avec lignes numérotées et saut à la ligne. Captures intégrées aux deux tailles, vérifications de saisie Unicode, d’annulation et d’aperçu en lecture seule. |
| Créer ou cadrer une conversation | Le modèle était masqué en Simulation et le choix s’appliquait indistinctement aux conversations. L’action d’application était visible dès l’ouverture du script existant. | Choix visible et mémorisé par conversation, provenance par réponse, et actions proposées après apparition d’un brouillon modifié. Le parcours clique sur Itérer, Envoyer, Appliquer et Enregistrer. Le smoke crée aussi un fichier depuis une conversation vide et le retrouve dans la bibliothèque. |
| Préparer deux workflows | Enregistrer une connexion impliquait de saisir manuellement les modèles au niveau global. Un réglage pouvait désactiver silencieusement le lancement réel ailleurs. | Connexions partagées, listes découvertes par fournisseur et cases à cocher dans le workflow. Le test UI sauvegarde le modèle dans un workflow puis vérifie l’absence de cette autorisation dans un second. |
| Lire le graphe et les paramètres en fenêtre compacte | Les titres des agents étaient tronqués. Le zoom recouvrait le graphe et l’action de l’inspecteur pouvait sortir du champ visible. | Cadrage à la largeur, titres sur deux lignes, zoom dans un pied réservé et actions fixes de l’inspecteur. |
| Suivre et reprendre un run | Le résultat d’un run apparaissait sous un autre script sélectionné. La navigation vers le bilan disparaissait avec les agents. Une simulation refusait les scripts qui nommaient un harnais réel. | Activité rattachée au fichier, bilan et retour persistants, mode simulation dédié. Un script déclarant Claude Code a été simulé et son harnais demandé est visible dans le détail. |

## Rejouer les contrôles

- Le script `scripts/smoke.sh` valide les contrats de l’app et du CLI.
- Le script `.agents/skills/workflow-app-visual/scripts/feedback.sh` pilote les contrôles de la fenêtre hors écran et enregistre les résultats et captures. Il utilise un catalogue de test pour le scénario de politique et le builder simulé pour le scénario d’édition.
- Le script de capture extrait les écrans `script`, `workflow`, `builder-models`, `activity` et les autres vues sur demande.

Les captures couvrent le rendu local et les interactions exercées. Une session graphique ordinaire permet de vérifier l’ouverture depuis le Finder, et les comptes de l’utilisateur servent à vérifier les connexions aux fournisseurs.
