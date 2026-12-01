# AgriReco

Un agriculteur dépose l'analyse de sol de ses champs (fichier CSV) et le système lui recommande automatiquement la culture à planter, en moins d'une minute, sur un tableau de bord web.

Projet de synthèse « Systèmes distribués et IA » (ECE Paris), équipe **agrinb27** : Stephie (partie A, modèle et API), Sarah (partie B, pipeline et tableau de bord), Nour (partie C, plateforme Azure, observabilité, CI/CD et coûts).

| Lien | Adresse |
| --- | --- |
| Tableau de bord | https://stagrinb27pipe.z28.web.core.windows.net |
| API (Container Apps) | https://api-agrinb27.whitepond-15a01181.francecentral.azurecontainerapps.io |
| Dernières inférences | https://func-agrinb27.azurewebsites.net/api/recent |

## Sommaire

1. [Architecture](#1-architecture)
2. [Région : choix et justification](#2-région--choix-et-justification)
3. [Jeu de données, modèle et métriques](#3-jeu-de-données-modèle-et-métriques)
4. [API d'inférence](#4-api-dinférence)
5. [Pipeline événementiel](#5-pipeline-événementiel)
6. [Persistance et tableau de bord](#6-persistance-et-tableau-de-bord)
7. [Observabilité et requêtes KQL](#7-observabilité-et-requêtes-kql)
8. [CI/CD et sécurité](#8-cicd-et-sécurité)
9. [Déploiement pas à pas](#9-déploiement-pas-à-pas)
10. [Restrictions Azure for Students et solutions](#10-restrictions-azure-for-students-et-solutions)
11. [Coûts et nettoyage](#11-coûts-et-nettoyage)
12. [Bonus : test de charge](#12-bonus--test-de-charge)
13. [Organisation du dépôt et documents](#13-organisation-du-dépôt-et-documents)

## 1. Architecture

![Schéma d'architecture](docs/architecture.png)

Source modifiable du schéma : [docs/architecture.svg](docs/architecture.svg).

1. Le fichier CSV est déposé dans le conteneur `input/` du compte de stockage `stagrinb27pipe`.
2. **Event Grid** publie l'événement `BlobCreated` (filtré sur `input/`) vers la fonction **dispatcher**, qui valide le fichier (extension, taille, colonnes). Un fichier invalide est déplacé dans `rejected/` avec un fichier `.reason.txt`.
3. Un fichier valide produit un message dans la file **`inference-requests`**.
4. La fonction **worker** lit le message, appelle l'API pour chaque ligne, puis écrit les résultats.
5. L'**API** FastAPI tourne dans **Azure Container Apps** et descend à 0 réplica sans trafic.
6. Les résultats vont dans `output/` (un JSON par inférence et un CSV complété) et dans **Cosmos DB**.
7. **Cosmos DB** (Free Tier) garde un document par inférence ; l'écriture en upsert empêche les doublons.
8. Le **tableau de bord** statique (conteneur `$web`) appelle la fonction **recent** toutes les 30 s.

Après 5 échecs, un message part dans `inference-requests-poison`. Application Insights reçoit la télémétrie de l'API et des fonctions.

### Ressources Azure

Toutes les ressources sont dans le groupe `rg-projet-agrinb27` (région `francecentral`), avec les étiquettes `projet=dscc` et `equipe=agrinb27`.

| Ressource | Nom | Rôle |
| --- | --- | --- |
| Groupe de ressources | `rg-projet-agrinb27` | Contient tout le projet ; supprimé en une commande à la fin |
| Cosmos DB (Free Tier) | `cosmos-agrinb27` | Base `pipeline`, conteneur `inferences` (clé `/fileName`, 400 RU/s) |
| Compte de stockage (Standard_LRS) | `stagrinb27pipe` | Conteneurs `input`, `output`, `rejected`, `models` ; file `inference-requests` ; site statique `$web` ; versionnage activé ; accès public aux blobs désactivé |
| Log Analytics | `log-agrinb27` | Journaux, plafond de 0,2 Go/jour |
| Application Insights | `appi-agrinb27` | Basé sur l'espace de travail ; télémétrie de l'API et des fonctions |
| Environnement Container Apps | `cae-agrinb27` | Héberge l'API |
| Container App | `api-agrinb27` | 0,25 vCPU, 0,5 Gio, 0 à 2 réplicas, sondes liveness et readiness |
| Function App (Flex Consumption) | `func-agrinb27` | Fonctions `dispatcher`, `worker`, `recent` (Python 3.12, 512 Mo) |
| Abonnement Event Grid | `blob-to-dispatcher` | `BlobCreated`, filtre de sujet `/blobServices/default/containers/input/` |
| Groupe d'actions | `ag-agrinb27` | Envoie l'e-mail des alertes |
| Alertes | `alerte-erreurs-agrinb27`, `alerte-api-4xx-agrinb27` | Requêtes en échec, erreurs 4xx de l'API |
| Identité managée | `id-github-agrinb27` | Utilisée par GitHub Actions (OIDC), Contributor sur le groupe uniquement |
| Budget | `Agricole` | 25 $, alertes à 20, 50 et 80 % |

## 2. Région : choix et justification

Région choisie : **francecentral** (Paris). Région de secours prévue : `germanywestcentral`.

- La stratégie de notre abonnement Azure for Students n'autorise que 5 régions : `francecentral`, `germanywestcentral`, `italynorth`, `austriaeast`, `switzerlandnorth`.
- Ces 5 régions figurent aussi dans `az functionapp list-flexconsumption-locations`, donc le plan Flex Consumption y est disponible.
- Nous avons choisi **francecentral** parce que c'est la plus proche de nos utilisateurs (latence la plus faible) et que les données restent en France.
- Pour valider la région tôt, nous avons créé Cosmos DB **en premier**, en ligne de commande : c'est le service le plus souvent refusé par manque de capacité. La création a réussi du premier coup.

## 3. Jeu de données, modèle et métriques

| Élément | Valeur |
| --- | --- |
| Jeu de données | Crop Recommendation Dataset (Kaggle), licence **Apache 2.0** |
| Taille | 2 200 lignes, 8 colonnes, aucune valeur manquante |
| Entrées | `N`, `P`, `K` (sol), `temperature` (°C), `humidity` (%), `ph`, `rainfall` (mm) |
| Tâche | Classification multiclasse : 22 cultures, 100 lignes chacune |
| Modèle | Forêt aléatoire (200 arbres), graine 42, 20 % de test stratifié (440 lignes) |
| Fichier | `model-1.0.0.joblib` (6,9 Mo), version sémantique **1.0.0** |

| Modèle (jeu de test) | Exactitude | F1 macro |
| --- | --- | --- |
| Référence naïve (culture la plus fréquente) | 0,0455 | 0,004 |
| Forêt aléatoire v1.0.0 | **0,9955** | **0,9955** |

Détails, analyse des 2 erreurs et commandes de réentraînement : [docs/MODELE_API.md](docs/MODELE_API.md).

## 4. API d'inférence

FastAPI (Python 3.12) avec validation Pydantic, dans une image multi-étapes `python:3.12-slim` lancée par un utilisateur non root (image de 413 Mo).

| Point de terminaison | Rôle |
| --- | --- |
| `GET /health` | État et temps de chargement du modèle |
| `GET /version` | Versions de l'API et du modèle |
| `POST /predict` | Recommandation de culture |
| `GET /metrics` | Nombre d'appels et latence moyenne |

Exemple d'appel :

```bash
curl -X POST https://api-agrinb27.whitepond-15a01181.francecentral.azurecontainerapps.io/predict \
  -H "Content-Type: application/json" \
  -d '{"N": 90, "P": 42, "K": 43, "temperature": 20.9, "humidity": 82, "ph": 6.5, "rainfall": 202.9}'
```

```json
{"crop": "rice", "confidence": 0.935, "model_version": "1.0.0", "latency_ms": 34.23}
```

Une valeur impossible (par exemple `"ph": 20`) renvoie `422`. Tests pytest : succès, entrée invalide (422), corps absent, `/health`.

Sur Azure : 0 à 2 réplicas (mise à l'échelle jusqu'à zéro), sondes liveness et readiness sur `/health` (port 8000, délai initial 10 s, expiration 5 s).

![Points de terminaison de l'API sur Azure](docs/captures/c-api-endpoints-azure.jpg)

Mise à l'échelle jusqu'à zéro : sur 24 heures, l'API reste à 0 réplica sans trafic et ne monte à 1 que pendant le test de charge et le déploiement.

![Nombre de réplicas de l'API sur 24 heures](docs/captures/c-replicas-zero.jpg)

## 5. Pipeline événementiel

Pourquoi Event Grid (et pas un déclencheur Blob) : l'événement contient déjà le nom du blob, son ETag et sa taille, et l'abonnement est filtré côté Azure sur `Microsoft.Storage.BlobCreated` et sur le dossier `input/`. Un dépôt dans `output/` ou `rejected/` ne déclenche donc jamais le pipeline.

**Exemple d'événement Event Grid reçu par `dispatcher`** (nom, ETag, taille et heure réels d'un dépôt du 01/12 ; `id`, `sequencer` et identifiant d'abonnement remplacés) :

```json
{
  "id": "8f4d5c2e-701e-0042-6a1b-4f3c2d000000",
  "topic": "/subscriptions/<id-abonnement>/resourceGroups/rg-projet-agrinb27/providers/Microsoft.Storage/storageAccounts/stagrinb27pipe",
  "subject": "/blobServices/default/containers/input/blobs/ferme_1_riziere_kql_1152.csv",
  "eventType": "Microsoft.Storage.BlobCreated",
  "eventTime": "2026-12-01T11:52:07Z",
  "dataVersion": "",
  "metadataVersion": "1",
  "data": {
    "api": "PutBlob",
    "contentType": "text/csv",
    "contentLength": 182,
    "blobType": "BlockBlob",
    "eTag": "0x8DF4FA18677C792",
    "url": "https://stagrinb27pipe.blob.core.windows.net/input/ferme_1_riziere_kql_1152.csv",
    "sequencer": "00000000000000000000000000012a5c0000000000000b4e",
    "storageDiagnostics": {"batchId": "..."}
  }
}
```

**Exemple de message de la file `inference-requests`** écrit par `dispatcher` pour ce fichier :

```json
{"blob": "ferme_1_riziere_kql_1152.csv", "etag": "0x8DF4FA18677C792", "size": 182, "time": "2026-12-01T11:52:08+00:00", "rows": 3}
```

- **Validation et rejet** : extension `.csv`, taille maximale, colonnes attendues ; sinon le fichier va dans `rejected/` avec la raison.
- **Reprises et file poison** (`host.json`) : `maxDequeueCount: 5`, `visibilityTimeout: 10 s`, `batchSize: 4`, puis `inference-requests-poison`.
- **Idempotence** : l'identifiant d'un document est nom du blob + ETag + numéro de ligne, écrit en upsert. Rejouer un message remplace au lieu de dupliquer ; redéposer le fichier (nouvel ETag) crée de nouvelles inférences.

Contrats, réglages de la Function App et tests locaux : [docs/PIPELINE.md](docs/PIPELINE.md).

## 6. Persistance et tableau de bord

- Cosmos DB Free Tier : base `pipeline`, conteneur `inferences`, clé de partition `/fileName`.
- Fonction HTTP `GET /api/recent` : les 20 dernières inférences en JSON. CORS limité à l'origine du site.
- Tableau de bord statique dans `$web` : 4 indicateurs, un graphique **Chart.js** (recommandations par culture) et un tableau, actualisés toutes les 30 s sans action manuelle.

![Tableau de bord en ligne](docs/captures/b-dashboard-chartjs-live.jpg)

## 7. Observabilité et requêtes KQL

- Application Insights `appi-agrinb27`, basé sur l'espace de travail Log Analytics `log-agrinb27` (plafond 0,2 Go/jour), connecté à l'API (distribution Azure Monitor OpenTelemetry) et à la Function App.
- Métriques personnalisées de l'API : **`inferences`** (nombre de prédictions) et **`model_latency_ms`** (temps de calcul du modèle).
- Alerte **`alerte-erreurs-agrinb27`** : plus de 5 requêtes en échec en 5 minutes → e-mail via le groupe d'actions `ag-agrinb27`. Elle a été déclenchée volontairement le 27/11 à 22:09 UTC, en envoyant une rafale de requêtes invalides à l'API.
- Seconde alerte `alerte-api-4xx-agrinb27` sur la métrique Requests de la Container App (codes 4xx).

![Alerte déclenchée le 27/11 (test volontaire) et le 01/12 (test de charge)](docs/captures/c-alertes-declenchees.jpg)

Les 3 requêtes, avec résultats et captures : [docs/KQL.md](docs/KQL.md).

**1. Inférences par heure**

```kusto
customMetrics
| where timestamp > ago(7d) and name == 'inferences'
| summarize inferences = sum(valueSum) by heure = bin(timestamp, 1h)
| order by heure asc
| render columnchart
```

![Inférences par heure](docs/captures/kql-1-inferences-par-heure.jpg)

**2. Les 5 fichiers les plus lents**

```kusto
let fichiers = traces
| where timestamp > ago(7d) and message startswith 'TERMINE'
| extend fichier = extract(@'TERMINE (\S+)', 1, message)
| project operation_Id, fichier;
requests
| where timestamp > ago(7d) and name has 'worker' and success == true
| join kind=inner fichiers on operation_Id
| project fichier, duree_ms = round(duration, 0), heure = timestamp
| top 5 by duree_ms desc
```

![5 fichiers les plus lents](docs/captures/kql-2-fichiers-les-plus-lents.jpg)

**3. Répartition des codes HTTP**

```kusto
requests
| where timestamp > ago(7d)
| summarize nombre = count() by composant = cloud_RoleName, operation = name, code_http = resultCode, succes = success
| order by composant asc, nombre desc
```

![Codes HTTP](docs/captures/kql-3-codes-http.jpg)

## 8. CI/CD et sécurité

- **`ci.yml`** (push et pull request) : lint `ruff` (`--select E4,E7,E9,F`), `pytest`, construction de l'image Docker et publication sur GHCR avec deux étiquettes : la version (`api/VERSION`) et le SHA du commit.
- **`pipeline-tests.yml`** : tests des fonctions de la partie B.
- **`deploy.yml`** (après un `ci` réussi sur `main`) : passe par l'environnement GitHub **`production`**, qui exige l'approbation manuelle d'un relecteur. Puis connexion à Azure par **OIDC**, mise à jour de la Container App avec l'image du commit, et déploiement de la Function App.
- Identité de déploiement : identité managée attribuée par l'utilisateur `id-github-agrinb27`, avec le rôle **Contributor limité au groupe de ressources**. Elle est fédérée avec le sujet `environment:production` du dépôt.
- **Secrets GitHub** : uniquement `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` et `AZURE_SUBSCRIPTION_ID` (des identifiants, pas des mots de passe).
- La **Function App** se connecte par son identité managée système, sans clé ni chaîne de connexion :
  - **Storage Blob Data Owner** et **Storage Queue Data Contributor** sur le compte de stockage uniquement ;
  - **Cosmos DB Built-in Data Contributor**.
  - Ces attributions de rôles ont été créées une seule fois par la propriétaire de l'abonnement ; le rôle Contributor de GitHub ne permet pas d'en créer.
- La chaîne de connexion Application Insights de l'API est stockée comme **secret Container Apps** (`appi-cs`), jamais dans Git.
- Preuve de déploiement : après un commit sur `main` et l'approbation, `GET /version` renvoie la nouvelle version (`{"api_version":"1.0.0","model_version":"1.0.0"}`).

## 9. Déploiement pas à pas

Tout le socle est décrit dans le script commenté [infra/deploy.sh](infra/deploy.sh). Il se lance dans Azure Cloud Shell (Bash) et exécute les étapes dans cet ordre :

1. **Préparer** : ouvrir Cloud Shell sur l'abonnement Azure for Students, cloner le dépôt, puis lancer :

   ```bash
   EMAIL=adresse@exemple.com bash infra/deploy.sh
   ```

   L'adresse reçoit les alertes ; elle n'est jamais écrite dans le dépôt.
2. **Fournisseurs et groupe** : enregistrement des fournisseurs de ressources, puis création du groupe avec les étiquettes `projet=dscc` et `equipe=agrinb27`.
3. **Cosmos DB en premier** (`--enable-free-tier true`), base `pipeline` et conteneur `inferences`.
4. **Stockage** : conteneurs, file, versionnage et site statique `$web`.
5. **Observabilité** : Log Analytics avec plafond de 0,2 Go/jour, puis Application Insights basé sur cet espace de travail.
6. **API** : environnement Container Apps, application `api-agrinb27` (image GHCR, 0 à 2 réplicas, sondes, secret `appi-cs`).
7. **Function App** Flex Consumption :
   - identité managée et attributions de rôles (Blob, Queue, Cosmos DB) ;
   - réglages (adresses uniquement) ;
   - CORS limité au site.
8. **Event Grid** : abonnement `blob-to-dispatcher`, filtré sur `BlobCreated` et `input/`. À créer après le premier déploiement du code des fonctions.
9. **Alertes** : groupe d'actions par e-mail et les 2 règles d'alerte.
10. **CI/CD** : identité `id-github-agrinb27`, informations d'identification fédérées et rôle Contributor sur le groupe.
11. **Côté GitHub** :
    - ajouter les 3 secrets ;
    - créer l'environnement `production` avec un relecteur obligatoire ;
    - pousser sur `main` : `ci` construit l'image, puis `deploy` attend l'approbation.
12. **Tableau de bord** : renseigner l'URL de la fonction `recent` dans `web/config.js`, puis le téléverser :

    ```bash
    az storage blob upload-batch -s web -d '$web' --account-name stagrinb27pipe --auth-mode login --overwrite
    ```

13. **Vérifier** :

    ```bash
    az storage blob upload -f samples/ferme_1_riziere.csv -c input -n ferme_1_riziere.csv --account-name stagrinb27pipe --auth-mode login
    ```

    Le résultat apparaît sur le tableau de bord en moins d'une minute. `samples/fichier_casse.csv` doit finir dans `rejected/`.

Le budget de 25 $ (alertes à 20, 50 et 80 %) se crée dans Cost Management, sur le groupe de ressources.

## 10. Restrictions Azure for Students et solutions

| Restriction ou problème rencontré | Solution appliquée |
| --- | --- |
| Seulement 5 régions autorisées par la stratégie de l'abonnement | Croisement avec les régions Flex Consumption, puis `francecentral` validée en créant Cosmos DB en premier |
| Une seule ressource Cosmos DB gratuite par abonnement, option impossible à ajouter après coup | Cosmos DB créé en premier, avec `--enable-free-tier true` |
| Un seul environnement Container Apps autorisé | Un seul environnement `cae-agrinb27` pour tout le projet |
| Pas d'Azure Container Registry (payant même inutilisé, ≈ 2,50 $) | Image publiée sur GitHub Container Registry (gratuit pour un dépôt public) |
| Static Web Apps non utilisée | Site statique hébergé dans le conteneur `$web` du compte de stockage |
| Connexion OIDC refusée (`AADSTS700213` : aucune identité fédérée correspondante) | Le job utilise l'environnement `production`, donc le sujet est `repo:<compte>/<dépôt>:environment:production` et non `ref:refs/heads/main` ; informations d'identification fédérées recréées avec ce sujet |
| Sondes de santé de la Container App non enregistrées depuis le portail | Sondes appliquées en ligne de commande avec un fichier YAML (`az containerapp update --yaml`) |
| API en échec au démarrage : `Instrumentation key cannot be none or empty` (secret de télémétrie vide, la commande qui le lisait avait échoué) | Secret `appi-cs` recréé avec la vraie valeur ; télémétrie rendue tolérante aux erreurs (PR #5) ; sondes réglées sur 10 s de délai initial et 5 s d'expiration |
| `az containerapp revision restart` non pris en charge sur cet environnement | Nouvelle révision créée par une mise à jour de la configuration |
| Cloud Shell déconnecté après inactivité (« Timeout waiting for token ») | Reconnexion avec `az login --identity` (la connexion par code est bloquée par l'école) |
| Sans plafond, la CLI peut créer un espace Log Analytics hors du groupe | Espace `log-agrinb27` créé explicitement dans le groupe, plafond 0,2 Go/jour, puis Application Insights rattaché à cet espace |

## 11. Coûts et nettoyage

- Estimation initiale : **0 à 3 $** sur 15 jours. Coût réel lu le 01/12 dans Cost Analysis filtrée sur `projet=dscc` : **0,01 $**.
- Budget **25 $** sur le groupe, alertes à 20, 50 et 80 %.
- Rapport complet (estimation, coût réel à J15, écart, preuve de suppression) : [docs/COUTS.md](docs/COUTS.md).

![Budget, plafond Log Analytics et étiquettes](docs/captures/c-budget-plafond-etiquettes.jpg)

Après la soutenance, dans les 48 h :

```bash
az group delete -n rg-projet-agrinb27 --yes
az group exists -n rg-projet-agrinb27     # doit afficher false
az group list -o table                     # aucun groupe DefaultResourceGroup-* restant
```

Ensuite, supprimer aussi les 3 secrets GitHub.

## 12. Bonus : test de charge

100 fichiers ont été déposés en rafale (7,4 s) alors que l'API était à 0 réplica :
- **400 sorties sur 400**, 0 rejet, 0 message dans la file poison ;
- 300 inférences, la dernière écrite environ 63 s après le début du dépôt ;
- mise à l'échelle jusqu'à **44 instances** de `dispatcher` et **7** de `worker`, et l'API est passée de 0 à 1 réplica.

Le démarrage à froid de l'API a provoqué 56 échecs du worker pendant les 40 premières secondes. Ces messages ont été retraités par la file, sans doublon. Analyse complète : [docs/CHARGE.md](docs/CHARGE.md), script [tools/load_test.sh](tools/load_test.sh).

## 13. Organisation du dépôt et documents

```
model/       entraînement (train.py), requirements.txt figé, métriques
api/         FastAPI, Dockerfile multi-étapes, tests, model-1.0.0.joblib
functions/   function_app.py (dispatcher, worker, recent), host.json, tests
web/         tableau de bord statique (Chart.js)
infra/       deploy.sh : script az commenté du socle
samples/     fichiers CSV de démonstration (valides et invalide)
tools/       fausse API, tests de bout en bout locaux, test de charge
docs/        schéma, captures, KQL, rapport de coûts, journal de temps
.github/     ci.yml, deploy.yml, pipeline-tests.yml
```

| Document | Contenu |
| --- | --- |
| [docs/MODELE_API.md](docs/MODELE_API.md) | Partie A : jeu de données, modèle, API, image Docker, télémétrie |
| [docs/PIPELINE.md](docs/PIPELINE.md) | Partie B : pipeline, contrats, idempotence, tests locaux, démo |
| [docs/KQL.md](docs/KQL.md) | Les 3 requêtes KQL, leurs résultats et captures |
| [docs/COUTS.md](docs/COUTS.md) | Rapport de coûts |
| [docs/CHARGE.md](docs/CHARGE.md) | Bonus : test de charge et analyse |
| [docs/journal.md](docs/journal.md) | Journal de temps et total par membre |
| [infra/deploy.sh](infra/deploy.sh) | Script de création du socle Azure |
