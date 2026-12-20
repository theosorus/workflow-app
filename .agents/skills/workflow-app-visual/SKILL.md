---
name: workflow-app-visual
description: Capture et vérifie le rendu SwiftUI de Dynamic Workflow dans workflow-app. Utilise ce skill pour examiner l’app macOS, produire des captures, vérifier une modification d’interface ou comparer son rendu avant et après.
---

# Vérifier le visuel de Dynamic Workflow

Depuis `workflow-app`, compile les sources de l’app et capture les vues réelles avec le helper du skill.

```sh
.agents/skills/workflow-app-visual/scripts/capture.sh --screens graph,builder,settings
```

Le helper affiche le chemin de chaque PNG. Ouvre les images obtenues pour examiner le contenu, le cadrage, la lisibilité et les contrôles touchés par la tâche. `--screens` accepte `graph`, `script`, `builder`, `settings`, `engine` (Connexions > Moteur local, traces comprises), `workflow`, `builder-models`, `launch`, `activity`, `history`, `board`, `harnesses`, `live`, `live-graph`, `live-agent` ou `all`. Les cinq dernières vues utilisent un workflow à trois harnais et un run arrêté à mi-parcours, rejoués localement par `live-fixture.mjs`. Utilise uniquement les vues utiles au changement. `--size 940x570` vérifie la fenêtre à sa taille minimale. Les réglages gardent la taille de leur feuille native.

Pour comparer avant et après, capture le même écran aux mêmes dimensions dans deux dossiers distincts avec `--output`. Par défaut chaque invocation crée un dossier sous `.build/visual/`.

La capture fonctionne sur macOS avec les outils Swift et les dépendances déjà installées de `../workflow-runtime`. Si le sandbox de SwiftPM refuse de démarrer dans la session gérée, relance avec les options SwiftPM suivantes.

```sh
.agents/skills/workflow-app-visual/scripts/capture.sh --screens graph -- --manifest-cache none --disable-sandbox
```

Le helper utilise une fenêtre AppKit transparente avec `NSHostingView`. Cette méthode rend les vues défilantes et les contrôles natifs qui disparaissent dans `ImageRenderer`. Il charge l’exemple embarqué dans une bibliothèque temporaire et utilise le harnais de simulation pour le builder et les runs. Le réglage fournisseur de démonstration vit uniquement en mémoire. La capture utilise le rendu hors écran. Vérifie séparément une interaction ou le lancement depuis le Finder si la tâche en dépend.

## Vérifier la traduction anglaise

```sh
DW_CAPTURE_LANG=en .agents/skills/workflow-app-visual/scripts/capture.sh --screens all --output .build/visual/en
swift .agents/skills/workflow-app-visual/scripts/ocr.swift .build/visual/en/*.png
```

`DW_CAPTURE_LANG=fr|en` impose la langue de l’interface aux captures. `ocr.swift` lit le texte réellement dessiné, y compris dans le graphe, et affiche une ligne `capture⇥texte` par ligne reconnue. En anglais, tout texte français restant est un oubli, sauf le contenu de démonstration : noms d’étapes, consignes et réponses des workflows d’exemple, fournisseur « Passerelle de développement ». Les textes d’accessibilité ne sont pas exposés par la capture hors écran : l’OCR ne voit que ce qui est affiché.

## Rejouer une itération dans le Builder

```sh
.agents/skills/workflow-app-visual/scripts/feedback.sh
```

Le test joue le parcours à 940 × 570 et 1200 × 780 points. Il actionne les boutons dans sa propre fenêtre AppKit en mesurant les contrôles SwiftUI via `feedbackTarget`, envoie une demande et clique sur une réponse de clarification. Il vérifie l’ouverture du Builder, la réception d’une proposition distincte, le fichier intact avant **Appliquer** et le JavaScript sauvegardé à la fin.

Il ouvre aussi les réglages de deux workflows avec le même catalogue simulé. Il coche puis enregistre un modèle pour le premier, vérifie que la simulation reste active et que le second garde sa propre sélection. Le sélecteur de modèle du Builder est testé séparément avec ce catalogue, et le modèle est retrouvé en revenant à la conversation.

La commande affiche le chemin de `feedback.json`, qui associe résultat attendu, résultat observé et PNG à chaque étape. Un échec donne un code de sortie non nul. Choisis une seule taille avec `--size 940x570`. La simulation et la bibliothèque temporaire sont les mêmes que pour les captures. Les options `--output` et `--` pour SwiftPM sont aussi disponibles.

## Rejouer le parcours avec de vrais agents

La suite `real` crée un workflow avec le Builder, le lance et lit le résultat avec les comptes de la machine. Elle consomme des crédits. Lance-la seulement si l’utilisateur le demande.

```sh
DW_REAL_BUILDER=claude-code DW_REAL_PROJECT=/chemin/du/projet \
DW_REAL_REQUEST="Codex liste les bugs, Claude Code conclut. Lecture seule." \
  .agents/skills/workflow-app-visual/scripts/feedback.sh --suite real --size 1200x780
```

`DW_REAL_HARNESSES=opencode,claude-code` impose ces harnais comme les boutons de la demande. `DW_REAL_MODEL` fixe le modèle de ce harnais, pour le Builder et pour l’exécution. Avec `DW_REAL_FALLBACK=opencode/fournisseur/modele`, un agent en échec est confié à ce harnais et l’exécution reprend.

## Tester le parcours Codex sans compte

```sh
scripts/local-codex.sh
scripts/local-codex.sh --size 1200x780
```

Ce test facultatif reste séparé de `feedback.sh`. Prévois macOS avec `sandbox-exec`, un binaire natif `codex` dans le `PATH` et Node.js avec zstd installé hors de `/Users`. Le pilote a été testé avec Codex 0.172.0 et Node.js 26.6.0.

Le pilote utilise les vues SwiftUI, le vrai moteur `dw` et le binaire Codex dans une bibliothèque et un dossier personnel temporaires. Un serveur HTTP sur `127.0.0.1` fournit le catalogue et trois réponses déterministes. Un second port local doit être inaccessible avant le démarrage de Codex. La configuration Codex par défaut pointe vers un chemin que le serveur refuse. Seul le profil choisi dans l’app peut réussir.

Le parcours teste le profil, le modèle, les réponses cliquables, l’ajout de Codex dans le script, la sélection du projet, les écarts de permissions et la reprise après rechargement de la bibliothèque. Il contrôle que la reprise ne demande aucune nouvelle génération. Les feuilles et le sélecteur sont montés dans la fenêtre de test transparente. Les réponses et les comptes de jetons sont fictifs. L’essai ne mesure ni la qualité d’un modèle distant ni la validité d’un compte.

La commande affiche le dossier sous `.build/visual/` contenant les captures, le script généré, les étapes dans `app.json` et le relevé des requêtes dans `proof.json`.
