# Journal de temps

Une ligne par séance de travail. Total par membre en bas.

| Date | Membre | Tâche | Durée | Blocage |
| --- | --- | --- | --- | --- |
| 23/11/2026 | Nour | Choix de la région (régions autorisées croisées avec Flex Consumption), enregistrement des fournisseurs, groupe de ressources et étiquettes, Cosmos DB Free Tier créé en premier | 1 h 30 | Seulement 5 régions autorisées |
| 24/11/2026 | Stephie | Création du dépôt GitHub et structure | 45 min | Mauvais dossier au départ, corrigé |
| 24/11/2026 | Stephie | API FastAPI, 4 tests, image Docker 384 Mo | 2 h 30 | Copier-coller bloqué, redémarrage du Mac |
| 24/11/2026 | Sarah | Partie B : dispatcher, worker, recent, file poison, fausse API, tableau de bord, tests (17) et test de bout en bout local (Azurite) | 5 h | Core Tools Azure Functions non installables dans l'environnement de test : fonctions testées par script ; à valider après déploiement |
| 24/11/2026 | Nour | Compte de stockage (conteneurs, file, versionnage, site `$web`), Log Analytics plafonné à 0,2 Go/jour, Application Insights, budget 25 $ | 1 h 30 | Cloud Shell déconnecté (« Timeout waiting for token ») |
| 25/11/2026 | Stephie | Fichier VERSION, fusion modèle + API, environnement production | 1 h | Copier-coller bloqué |
| 25/11/2026 | Nour | Environnement Container Apps et API, Function App Flex Consumption, identité managée et rôles (Blob, Queue, Cosmos DB), CORS | 2 h | Un seul environnement Container Apps autorisé ; sondes non enregistrées dans le portail, appliquées en CLI |
| 26/11/2026 | Sarah | Partie B : corrections après relecture (déclencheur Event Grid, file inference-requests, message blob/ETag/taille/heure, id blob+ETag+ligne, JSON par inférence dans output/, recent = 20, requests.Session unique), 25 tests | 2 h 30 | — |
| 26/11/2026 | Stephie | Secrets GitHub, documentation partie A, captures | 1 h 30 | |
| 26/11/2026 | Nour | Identité GitHub OIDC et informations fédérées, environnement production, abonnement Event Grid, premier déploiement de bout en bout | 1 h 30 | AADSTS700213 : sujet fédéré à corriger en `environment:production` |
| 27/11/2026 | Stephie | Correction de la télémétrie (crash au démarrage sur Azure) | 1 h 30 | Révision Unhealthy |
| 27/11/2026 | Nour | Télémétrie de l'API (secret `appi-cs`), groupe d'actions, 2 alertes, déclenchement volontaire de l'alerte | 2 h | Secret de télémétrie vide → API en échec ; `revision restart` non pris en charge |
| 28/11/2026 | Nour | Vérification de bout en bout (fichier valide, invalide, file poison), réplicas à 0, captures | 1 h | — |
| 01/12/2026 | Sarah | Capture du tableau de bord en production (20 dernières inférences) | 15 min | |
| 01/12/2026 | Nour | 3 requêtes KQL et captures, script `infra/deploy.sh`, schéma d'architecture, README, rapport de coûts, graphique Chart.js du tableau de bord | 2 h 30 | Aucun |
| 01/12/2026 | Nour | Bonus : test de charge (100 fichiers en rafale) et analyse KQL de la mise à l'échelle | 45 min | Pas de rôle de données sur le stockage : dépôt avec la clé du compte (`--auth-mode key`) ; extension CLI App Insights inutilisable dans Cloud Shell : requêtes passées par l'API de gestion |

## Total par membre

| Membre | Partie | Total |
| --- | --- | --- |
| Stephie | A : modèle et API | 7 h 15 |
| Sarah | B : pipeline et tableau de bord | 7 h 45 |
| Nour | C : plateforme Azure, observabilité, CI/CD, coûts | 12 h 45 |
