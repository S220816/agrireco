# Bonus : test de charge (100 fichiers en rafale)

Script : [tools/load_test.sh](../tools/load_test.sh), lancé dans Azure Cloud Shell le 01/12/2026.

- 100 fichiers CSV de 3 lignes (`charge_121106_001.csv` à `charge_121106_100.csv`), soit 300 prédictions.
- Les 100 fichiers ont été déposés dans `input/` en **7,4 s**, avec 16 téléversements en parallèle, à partir de 12:11:06 UTC.
- Au départ, l'API était à **0 réplica** : le test mesure donc aussi le démarrage à froid.

## Résultat

| Vérification | Résultat |
| --- | --- |
| Fichiers dans `output/` | **400 blobs** (100 × 3 JSON + 100 CSV de résultats), aucun manquant |
| Fichiers rejetés | 0 |
| File `inference-requests-poison` | 0 message |
| Métrique `inferences` | **300**, une par ligne |
| Dernier résultat écrit | 12:12:09 UTC, soit **≈ 63 s** après le début du dépôt |

![Analyse du test de charge](captures/bonus-test-de-charge.jpg)

## Mise à l'échelle (Application Insights, requêtes de 12:11 à 12:20)

| Composant | Appels | Échecs | p50 | p95 | Instances |
| --- | --- | --- | --- | --- | --- |
| `dispatcher` (Event Grid) | 100 | 0 | 53 ms | 1,9 s | **44** |
| `worker` (file) | 156 | 56 | 31,3 s | 40,4 s | **7** |
| API `POST /predict` | 130* | 0 | 233 ms | 1,9 s | 1 réplica (0 avant le test) |

\* La télémétrie des requêtes de l'API est échantillonnée. La métrique personnalisée `inferences`, elle, compte bien les 300 prédictions.

Exécutions du worker par tranche de 10 s :

| Tranche | Réussites | Échecs | Instances | p50 |
| --- | --- | --- | --- | --- |
| 12:11:10 | 28 | 56 | 7 | 32,1 s |
| 12:11:50 | 25 | 0 | 3 | 8,0 s |
| 12:12:00 | 47 | 0 | 4 | 4,7 s |

Latence du modèle sous charge (`model_latency_ms`) : moyenne 313 ms et maximum 1,08 s, sur 300 mesures. Hors charge, elle est d'environ 25 ms.

## Analyse

- **Functions (Flex Consumption)** :
  - Le dispatcher a monté jusqu'à 44 instances pour absorber les 100 événements Event Grid presque en même temps.
  - Le worker a monté jusqu'à 7 instances, chacune traitant 4 messages à la fois (`batchSize: 4`).
- **Démarrage à froid de l'API** :
  - Au début, l'API était à 0 réplica, donc les premiers appels du worker ont attendu son démarrage.
  - 56 exécutions ont dépassé le délai et ont échoué (`RpcException`). Leurs messages sont redevenus visibles dans la file puis ont été retraités.
  - Résultat : 0 message dans la file poison, 0 doublon grâce à l'upsert sur blob + ETag + ligne, et les 300 prédictions ont été faites.
- **Container Apps** : une fois démarrée, l'API a suivi la charge avec un seul réplica de 0,25 vCPU sans aucune erreur. La règle HTTP n'a pas eu besoin d'ajouter le second réplica (maximum 2).
- **Latence** : sur un seul petit réplica, la latence du modèle monte de ≈ 25 ms à ≈ 313 ms en moyenne, parce que les requêtes simultanées se partagent 0,25 vCPU. Elle reste sous 1 s pour la quasi-totalité des prédictions.

## Pistes d'amélioration

- Le jour d'une démonstration, garder **1 réplica minimum** pour supprimer le démarrage à froid (coût de quelques centimes par jour).
- Faire appeler `/health` par le worker avant le premier `/predict`, pour réveiller l'API.
- Abaisser le seuil de mise à l'échelle HTTP (requêtes simultanées par réplica) pour que le second réplica démarre plus tôt.

Coût du test : 300 prédictions et quelques centaines de transactions de stockage, soit moins d'un centime, dans l'enveloppe de 25 $.
