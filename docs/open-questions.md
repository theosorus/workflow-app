# Questions ouvertes côté app

Rien ici n'est décidé. Les questions qui touchent aussi le runtime renvoient à `workflow-runtime/docs/open-questions.md`.

### QA2. Synchronisation graphe et script

La première version affiche l’analyse statique du runtime et édite les arguments d’agents (A6). Reste à décider d’une forme canonique et d’une édition structurelle du graphe (runtime Q13 et Q14).

### QA3. Représenter la partie dynamique

Structure statique avant le run, trace réelle pendant et après (nombre d'agents effectif, chemins pris). Comment dessiner un fan-out de taille inconnue, une boucle jusqu'à convergence, un `workflow()` imbriqué ?

### QA4. Terminal d'un agent

La première version utilise le flux structuré (A5). Reste à décider si certains harnais ont besoin d’un terminal interactif. Voir runtime Q18.

### QA5. Formulaire de départ du builder

Quelles cases à cocher pour préciser le besoin, en plus de "pose-moi des questions" ? À définir avec le skill du builder.
