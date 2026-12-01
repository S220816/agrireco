# Rapport de coûts : AgriReco (équipe agrinb27)

Abonnement Azure for Students · groupe `rg-projet-agrinb27` · région `francecentral` · étiquettes `projet=dscc`, `equipe=agrinb27` · enveloppe autorisée : 25 $.

## 1. Estimation initiale (avant déploiement)

| Service | Choix qui limite le coût | Estimation sur 15 jours |
| --- | --- | --- |
| Functions (Flex Consumption) | Paiement à l'usage, aucune instance toujours active | 0 $ |
| Container Apps (Consumption) | 0,25 vCPU, 0,5 Gio, **0 réplica sans trafic** | 0 $ |
| Event Grid | Quelques centaines d'événements (100 000 gratuits) | 0 $ |
| Stockage (Blob, file, `$web`) | Standard_LRS, fichiers de quelques Ko | < 0,20 $ |
| Cosmos DB | **Free Tier** (1 000 RU/s et 25 Go gratuits), conteneur à 400 RU/s | 0 $ |
| Application Insights / Log Analytics | 5 Go gratuits par mois, **plafond 0,2 Go/jour** | 0 $ |
| Alertes (2 règles de métrique) | Quelques centimes par règle et par mois | < 0,50 $ |
| Registre d'images | **GHCR** (gratuit, dépôt public) au lieu d'ACR Basic (≈ 2,50 $) | 0 $ |
| **Total** | | **0 à 3 $** |

Garde-fous : budget **25 $** sur le groupe de ressources avec alertes par e-mail à **20, 50 et 80 %** ; plafond journalier de Log Analytics ; aucune ressource facturée au temps (pas d'ACR, pas d'API Management, pas de réplica minimum).

## 2. Coût réel

Lecture dans **Cost Management → Analyse du coût**, étendue abonnement Azure for Students, vue « Coûts cumulés », période du 2 novembre au 1er décembre 2026, **filtre Étiquette `projet` = `dscc`** :

| Date | Coût réel cumulé du projet |
| --- | --- |
| 01/12/2026 (J8, dernière lecture avant la soutenance) | **0,01 $** |

![Cost Analysis filtrée sur projet=dscc : total](captures/couts-j8-cost-analysis-total.jpg)

![Cost Analysis filtrée sur projet=dscc : par service, région et groupe](captures/couts-j8-cost-analysis-detail.jpg)

Répartition :
- **Stockage** : 0,01 $ (transactions Blob et file) ;
- **Bande passante** : moins de 0,01 $ ;
- **App Service (Functions), Cosmos DB et Azure Monitor** : 0,00 $ ;
- tout est en `francecentral` et dans le groupe `rg-projet-agrinb27`.

La lecture a été faite à J8 et non à J15 pour que le rapport soit complet avant la soutenance. Toutes les ressources descendent à zéro sans trafic, donc le coût restant jusqu'à J15 est négligeable.

Le compteur du budget « Agricole » affichait 0,046 $. Ce compteur ne passe pas par le filtre d'étiquette et peut donc inclure des coûts non étiquetés. Il reste lui aussi très loin du premier seuil (20 % = 5 $).

## 3. Écart entre estimation et réel

| | Montant |
| --- | --- |
| Estimation initiale | 0 à 3 $ |
| Coût réel (étiquette `projet=dscc`) | 0,01 $ |
| Écart | **en bas de la fourchette**, moins de 1 % de l'enveloppe de 25 $ |

Explication de l'écart :
- **API** : elle descend à 0 réplica dès qu'il n'y a plus de trafic. Elle ne coûte que pendant les tests, les démonstrations et le test de charge, ce qui reste dans l'offre gratuite de Container Apps.
- **Fonctions et Event Grid** : quelques centaines d'exécutions, très loin des quotas gratuits.
- **Cosmos DB** : 0 $ grâce au Free Tier, le conteneur reste sous les 1 000 RU/s gratuites.
- **Télémétrie** : largement sous 0,2 Go/jour.
- **Le seul poste payant** est le stockage : quelques milliers de transactions, soit quelques centimes.
- **Registre d'images** : choisir GHCR plutôt qu'ACR a évité le seul service payant même inutilisé (≈ 2,50 $).

## 4. Preuve de suppression (après la soutenance)

```bash
az group delete -n rg-projet-agrinb27 --yes
az group exists -n rg-projet-agrinb27   # false
az group list -o table                   # aucun groupe DefaultResourceGroup-* restant
```

Captures à ajouter :

- `docs/captures/suppression-group-exists.png`
- `docs/captures/suppression-group-list.png`

Les secrets GitHub (`AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`) sont supprimés en même temps.
