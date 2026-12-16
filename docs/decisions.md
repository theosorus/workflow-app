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
