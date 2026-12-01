#!/usr/bin/env bash
# =============================================================================
# AgriReco - creation de toute la plateforme Azure (partie C)
# -----------------------------------------------------------------------------
# A lancer dans Azure Cloud Shell (Bash) ou avec Azure CLI 2.9x en local,
# connecte a l'abonnement d'integration (role Owner necessaire une seule fois,
# pour les attributions de roles).
#
# Ce script reprend, dans l'ordre, les commandes reellement utilisees pour le
# projet. Il est idempotent pour l'essentiel : le relancer met a jour les
# ressources existantes au lieu d'en creer de nouvelles.
#
# Usage :
#   EMAIL=vous@exemple.fr bash infra/deploy.sh   # tout creer / mettre a jour
# =============================================================================
set -euo pipefail

# --- 0. Parametres -----------------------------------------------------------
EQ=agrinb27                       # nom de l'equipe (sert a tous les noms)
LOC=francecentral                 # region choisie (voir README : regions autorisees x Flex Consumption)
RG=rg-projet-$EQ
ST=st${EQ}pipe                    # compte de stockage : minuscules, sans tiret, unique au monde
COSMOS=cosmos-$EQ
LAW=log-$EQ                       # espace de travail Log Analytics
AI=appi-$EQ                       # Application Insights
ENV=cae-$EQ                       # environnement Container Apps (un seul autorise)
API=api-$EQ                       # Container App de l'API
FUNC=func-$EQ                     # Function App (dispatcher, worker, recent)
ID=id-github-$EQ                  # identite managee utilisee par GitHub Actions
AG=ag-$EQ                         # groupe d'actions (e-mail des alertes)
GH_REPO=S220816/agrireco          # depot GitHub (compte/depot)
IMAGE=ghcr.io/s220816/agrireco/api:1.0.0   # image publiee par ci.yml
EMAIL=${EMAIL:?"Indiquez l'e-mail des alertes : EMAIL=vous@exemple.fr bash infra/deploy.sh"}

SUB_ID=$(az account show --query id -o tsv)

# --- 1. Fournisseurs de ressources (une fois par abonnement) -----------------
for p in Microsoft.Web Microsoft.App Microsoft.EventGrid Microsoft.DocumentDB \
         Microsoft.OperationalInsights Microsoft.Insights Microsoft.ManagedIdentity; do
  az provider register --namespace "$p" -o none
done

# --- 2. Groupe de ressources avec les etiquettes du projet -------------------
az group create -n "$RG" -l "$LOC" --tags projet=dscc equipe="$EQ" -o none

# --- 3. Cosmos DB Free Tier EN PREMIER (service le plus souvent refuse) ------
# L'option Free Tier se choisit a la creation et ne peut pas etre ajoutee apres.
az cosmosdb create -n "$COSMOS" -g "$RG" --enable-free-tier true \
  --locations regionName="$LOC" failoverPriority=0 isZoneRedundant=False -o none
az cosmosdb sql database create -a "$COSMOS" -g "$RG" -n pipeline --throughput 400 -o none
az cosmosdb sql container create -a "$COSMOS" -g "$RG" -d pipeline -n inferences \
  --partition-key-path /fileName -o none

# --- 4. Stockage : conteneurs, file, site statique, versionnage --------------
az storage account create -n "$ST" -g "$RG" -l "$LOC" --sku Standard_LRS --kind StorageV2 \
  --min-tls-version TLS1_2 --allow-blob-public-access false -o none
for c in input output rejected models; do
  az storage container create --account-name "$ST" -n "$c" --auth-mode login -o none
done
az storage queue create --account-name "$ST" -n inference-requests --auth-mode login -o none
az storage account blob-service-properties update -n "$ST" -g "$RG" --enable-versioning true -o none
az storage blob service-properties update --account-name "$ST" --static-website \
  --index-document index.html --auth-mode login -o none
WEB=$(az storage account show -n "$ST" -g "$RG" --query primaryEndpoints.web -o tsv)

# --- 5. Supervision : Log Analytics plafonne + Application Insights ----------
# Crees AVANT le reste, dans le groupe du projet, avec un plafond de 0,2 Go/jour.
az monitor log-analytics workspace create -g "$RG" -n "$LAW" -l "$LOC" --quota 0.2 -o none
LAW_ID=$(az monitor log-analytics workspace show -g "$RG" -n "$LAW" --query id -o tsv)
az monitor app-insights component create --app "$AI" -g "$RG" -l "$LOC" --workspace "$LAW_ID" -o none
AI_ID=$(az monitor app-insights component show --app "$AI" -g "$RG" --query id -o tsv)
AI_CS=$(az monitor app-insights component show --app "$AI" -g "$RG" --query connectionString -o tsv)
# Verification : une chaine vide ferait planter l'API (incident du 27/11, voir README).
[ -n "$AI_CS" ] || { echo "Chaine de connexion Application Insights vide : arret."; exit 1; }

# --- 6. API : environnement Container Apps + application ---------------------
az containerapp env create -n "$ENV" -g "$RG" -l "$LOC" \
  --logs-workspace-id "$(az monitor log-analytics workspace show -g "$RG" -n "$LAW" --query customerId -o tsv)" \
  --logs-workspace-key "$(az monitor log-analytics workspace get-shared-keys -g "$RG" -n "$LAW" --query primarySharedKey -o tsv)" \
  -o none
# 0,25 vCPU / 0,5 Gio, 0 a 2 replicas : l'API descend a zero sans trafic (0 $ au repos).
az containerapp create -n "$API" -g "$RG" --environment "$ENV" --image "$IMAGE" \
  --target-port 8000 --ingress external --cpu 0.25 --memory 0.5Gi \
  --min-replicas 0 --max-replicas 2 -o none
# Telemetrie : la chaine de connexion est stockee comme SECRET, jamais en clair.
az containerapp secret set -n "$API" -g "$RG" --secrets appi-cs="$AI_CS" -o none
# Sondes liveness + readiness sur /health (delai 10 s, timeout 5 s : a 0,25 vCPU,
# le demarrage avec telemetrie prend environ 8 s). Le portail n'enregistrait pas
# ce reglage : on modifie le modele de la revision en YAML (JSON valide).
az containerapp show -n "$API" -g "$RG" -o json > /tmp/api.json
python3 - <<'EOF'
import json
d = json.load(open('/tmp/api.json'))
t = d['properties']['template']
c = t['containers'][0]
c['probes'] = [{'type': k, 'httpGet': {'path': '/health', 'port': 8000},
                'initialDelaySeconds': 10, 'periodSeconds': 10,
                'timeoutSeconds': 5, 'failureThreshold': 3}
               for k in ('Liveness', 'Readiness')]
env = [e for e in (c.get('env') or []) if e['name'] != 'APPLICATIONINSIGHTS_CONNECTION_STRING']
env.append({'name': 'APPLICATIONINSIGHTS_CONNECTION_STRING', 'secretRef': 'appi-cs'})
c['env'] = env
json.dump({'properties': {'template': t}}, open('/tmp/api.yaml', 'w'))
EOF
az containerapp update -n "$API" -g "$RG" --yaml /tmp/api.yaml -o none
API_HOST=$(az containerapp show -n "$API" -g "$RG" --query properties.configuration.ingress.fqdn -o tsv)

# --- 7. Function App Flex Consumption (Python 3.12, 512 Mo) ------------------
az functionapp create -n "$FUNC" -g "$RG" --storage-account "$ST" --app-insights "$AI" \
  --flexconsumption-location "$LOC" --runtime python --runtime-version 3.12 \
  --instance-memory 512 -o none
# Reglages : uniquement des adresses (connexions par identite, aucune cle).
az functionapp config appsettings set -n "$FUNC" -g "$RG" -o none --settings \
  AGRI_STORAGE__blobServiceUri="https://$ST.blob.core.windows.net" \
  AGRI_STORAGE__queueServiceUri="https://$ST.queue.core.windows.net" \
  COSMOS_ENDPOINT="https://$COSMOS.documents.azure.com:443/" \
  COSMOS_DATABASE=pipeline COSMOS_CONTAINER=inferences \
  QUEUE_NAME=inference-requests API_URL="https://$API_HOST"
# CORS : seul le tableau de bord ($web) peut appeler /api/recent.
az functionapp cors add -n "$FUNC" -g "$RG" --allowed-origins "${WEB%/}" -o none

# --- 8. Identite de la Function App + roles (faits UNE FOIS par le proprietaire)
az functionapp identity assign -n "$FUNC" -g "$RG" -o none
PID=$(az functionapp identity show -n "$FUNC" -g "$RG" --query principalId -o tsv)
ST_ID=$(az storage account show -n "$ST" -g "$RG" --query id -o tsv)
for r in "Storage Blob Data Owner" "Storage Queue Data Contributor"; do
  az role assignment create --role "$r" --assignee-object-id "$PID" \
    --assignee-principal-type ServicePrincipal --scope "$ST_ID" -o none
done
# Plan de donnees Cosmos DB (Built-in Data Contributor) : ce n'est pas un role Azure RBAC.
az cosmosdb sql role assignment create -a "$COSMOS" -g "$RG" --scope / \
  --principal-id "$PID" --role-definition-id 00000000-0000-0000-0000-000000000002 -o none

# --- 9. Event Grid -> dispatcher (APRES le premier deploiement du code) -------
# Filtre : evenement BlobCreated, dossier input/ seulement (output/ et rejected/
# ne declenchent rien, donc pas de boucle).
az eventgrid event-subscription create -n blob-to-dispatcher \
  --source-resource-id "$ST_ID" \
  --endpoint-type azurefunction \
  --endpoint "$(az functionapp show -n "$FUNC" -g "$RG" --query id -o tsv)/functions/dispatcher" \
  --included-event-types Microsoft.Storage.BlobCreated \
  --subject-begins-with /blobServices/default/containers/input/ -o none

# --- 10. Alertes : groupe d'actions + 2 alertes de metrique -------------------
az monitor action-group create -n "$AG" -g "$RG" --short-name agrireco \
  --action email alerte-equipe "$EMAIL" -o none
AG_ID=$(az monitor action-group show -n "$AG" -g "$RG" --query id -o tsv)
# Alerte applicative (Application Insights) : plus de 5 requetes en echec en 5 min.
az monitor metrics alert create -n alerte-erreurs-$EQ -g "$RG" --scopes "$AI_ID" \
  --condition "count requests/failed > 5" --window-size 5m --evaluation-frequency 1m \
  --action "$AG_ID" --severity 2 -o none
# Alerte plateforme (Container Apps) : independante de la telemetrie de l'API.
az monitor metrics alert create -n alerte-api-4xx-$EQ -g "$RG" \
  --scopes "$(az containerapp show -n "$API" -g "$RG" --query id -o tsv)" \
  --condition "total Requests > 5 where statusCodeCategory includes 4xx" \
  --window-size 5m --evaluation-frequency 1m --action "$AG_ID" --severity 2 -o none

# --- 11. Budget de 25 $ avec alertes a 20, 50 et 80 % ------------------------
# (cree dans le portail : Gestion des couts > Budgets, filtre sur le groupe rg-projet-$EQ)

# --- 12. Identite pour GitHub Actions (OIDC, aucun secret) -------------------
az identity create -n "$ID" -g "$RG" -o none
# ATTENTION (AADSTS700213) : GitHub presente un sujet avec les identifiants
# numeriques du compte et du depot. Le sujet doit correspondre EXACTEMENT :
#   repo:<compte>@<id compte>/<depot>@<id depot>:environment:production
# Les identifiants numeriques se lisent dans l'erreur du premier essai.
az identity federated-credential create -n github-main-ids --identity-name "$ID" -g "$RG" \
  --issuer https://token.actions.githubusercontent.com \
  --subject "repo:S220816@149324065/agrireco@1469852943:environment:production" \
  --audiences api://AzureADTokenExchange -o none
# Moindre privilege : Contributor sur le SEUL groupe de ressources.
az role assignment create --role Contributor \
  --assignee-object-id "$(az identity show -n "$ID" -g "$RG" --query principalId -o tsv)" \
  --assignee-principal-type ServicePrincipal \
  --scope "$(az group show -n "$RG" --query id -o tsv)" -o none

# Valeurs a copier dans GitHub > Settings > Secrets and variables > Actions :
echo "AZURE_CLIENT_ID       = $(az identity show -n "$ID" -g "$RG" --query clientId -o tsv)"
echo "AZURE_TENANT_ID       = $(az account show --query tenantId -o tsv)"
echo "AZURE_SUBSCRIPTION_ID = $SUB_ID"

# --- 13. Verifications rapides -----------------------------------------------
echo "API         : https://$API_HOST/health"
echo "Tableau bord: $WEB"
curl -s -m 60 "https://$API_HOST/health" || true
echo

# =============================================================================
# NETTOYAGE (apres la soutenance, dans les 48 h) - a lancer a la main :
#   az group delete -n rg-projet-agrinb27 --yes
#   az group exists -n rg-projet-agrinb27          # doit afficher false
#   az group list -o table                          # aucun DefaultResourceGroup-* restant
# puis supprimer les 3 secrets AZURE_* dans GitHub.
# =============================================================================
