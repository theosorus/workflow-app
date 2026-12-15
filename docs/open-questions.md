# Questions ouvertes côté app

Rien ici n'est décidé. Les questions qui touchent aussi le runtime renvoient à `workflow-runtime/docs/open-questions.md`.

### QA1. Stack

Options discutées pendant le cadrage :

- Electron : node-pty et xterm.js pour les terminaux, React Flow (xyflow) pour le graphe. Le plus rapide pour itérer. Proposition retenue à l'époque, quand le runtime devait vivre dans l'app.
- Tauri : plus léger. Avec un runtime séparé (D3), l'app lance de toute façon le serveur du runtime à côté, ce qui réduit l'avantage d'Electron "tout dans un process".
- SwiftUI natif : écarté pendant le cadrage, l'éditeur de graphe et les terminaux coûteraient trop cher.

À rouvrir maintenant que le runtime est séparé.

### QA2. Synchronisation graphe et script

Voir runtime Q13 et Q14 (forme canonique, analyse statique, linter). Côté app : un éditeur de code (Monaco, par exemple) à côté du graphe pour la logique de contrôle, l'inspecteur pour les paramètres d'agents.

### QA3. Représenter la partie dynamique

Structure statique avant le run, trace réelle pendant et après (nombre d'agents effectif, chemins pris). Comment dessiner un fan-out de taille inconnue, une boucle jusqu'à convergence, un `workflow()` imbriqué ?

### QA4. Terminal d'un agent

Flux d'événements structuré ou vrai terminal ? Voir runtime Q18.

### QA5. Formulaire de départ du builder

Quelles cases à cocher pour préciser le besoin, en plus de "pose-moi des questions" ? À définir avec le skill du builder.
