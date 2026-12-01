## Requêtes KQL

Les 3 requêtes demandées par le sujet (section 4.5), exécutées le 01/12/2026 dans
**appi-agrinb27 → Journaux** (Application Insights, mode KQL), sur les 7 derniers jours.

### 1. Inférences par heure

```kusto
customMetrics
| where timestamp > ago(7d) and name == 'inferences'
| summarize inferences = sum(valueSum) by heure = bin(timestamp, 1h)
| order by heure asc
| render columnchart
```

Métrique personnalisée `inferences` émise par l'API (OpenTelemetry). On voit les tests du
27-28/11 puis le lot de 3 fermes déposé le 01/12 vers 12 h UTC (9 parcelles, donc 9 inférences).

![Inférences par heure](captures/kql-1-inferences-par-heure.jpg)

### 2. Les 5 fichiers les plus lents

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

Chaque exécution du `worker` est reliée au nom de son fichier grâce au journal
`TERMINE <fichier>` (même `operation_Id`). Un fichier complet (appel de l'API pour chaque
parcelle + écriture dans `output/` et Cosmos DB) prend entre 1,3 et 1,6 s.

![5 fichiers les plus lents](captures/kql-2-fichiers-les-plus-lents.jpg)

### 3. Répartition des codes HTTP et des erreurs

```kusto
requests
| where timestamp > ago(7d)
| summarize nombre = count() by composant = cloud_RoleName, operation = name,
            code_http = resultCode, succes = success
| order by composant asc, nombre desc
```

Lecture :
- **API** (`unknown_service:python3.12`) : `GET /health` en 200 (appels des sondes liveness /
  readiness), `POST /predict` en 200 (prédictions) et en **422** (requêtes invalides envoyées
  volontairement pour déclencher l'alerte ; la télémétrie échantillonne une partie des appels), un 404 sur `/favicon.ico` (navigateur).
- **Function App** (`func-agrinb27`) : `recent` toujours en succès (tableau de bord),
  `dispatcher` en succès, et `worker` avec **8 échecs** : ce sont les tentatives faites le 27/11 pendant
  que l'API était indisponible (reprises automatiques, puis file `inference-requests-poison`).

![Codes HTTP et erreurs](captures/kql-3-codes-http.jpg)
