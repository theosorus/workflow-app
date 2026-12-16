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
