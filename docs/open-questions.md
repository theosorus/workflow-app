# Questions ouvertes côté app

Rien ici n'est décidé. Les questions qui touchent aussi le runtime renvoient à `workflow-runtime/docs/open-questions.md`.

### QA2. Synchronisation graphe et script

La première version affiche l’analyse statique du runtime et édite les arguments d’agents (A6). Reste à décider d’une forme canonique et d’une édition structurelle du graphe (runtime Q13 et Q14).

### QA3. Représenter la partie dynamique

Le graphe montre l’état réel de chaque carte et, pour une boucle ou un fan-out, le nombre d’appels terminés (A15). Reste à décider comment déplier ces appels dans le graphe, et comment dessiner un `workflow()` imbriqué, dont les appels n’ont pas de carte.

### QA4. Terminal d'un agent

La première version utilise le flux structuré (A5). Reste à décider si certains harnais ont besoin d’un terminal interactif. Voir runtime Q18.
