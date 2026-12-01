#!/usr/bin/env bash
# Test de charge (bonus) : 100 fichiers CSV déposés en rafale dans input/.
# À lancer dans Azure Cloud Shell (Bash), connecté à l'abonnement du projet.
# Coût : 100 fichiers x 3 lignes = 300 prédictions, quelques centimes au plus.
#
#   bash tools/load_test.sh            # 100 fichiers
#   N=20 bash tools/load_test.sh       # moins de fichiers
#   AUTH=key bash tools/load_test.sh   # sans rôle de données sur le stockage
set -euo pipefail

ACCOUNT=${ACCOUNT:-stagrinb27pipe}
N=${N:-100}
# login = rôle de données Blob/Queue requis ; key = clé du compte lue par az (rôle Owner ou Contributor suffit)
AUTH=${AUTH:-login}
TAG=charge_$(date -u +%H%M%S)
DIR=$(mktemp -d)

# 1. Générer N fichiers de 3 lignes (valeurs réalistes du jeu de données)
for i in $(seq -w 1 "$N"); do
  cat > "$DIR/${TAG}_$i.csv" <<EOF
field_id,N,P,K,temperature,humidity,ph,rainfall
C$i-a,90,42,43,20.9,82,6.5,202.9
C$i-b,40,72,77,17.0,16.9,7.5,88.6
C$i-c,20,30,10,28.0,60.0,6.8,80.0
EOF
done
echo "Fichiers générés : $N (préfixe $TAG)"

# 2. Dépôt en rafale (téléversements parallèles)
START=$(date -u +%Y-%m-%dT%H:%M:%SZ)
time az storage blob upload-batch -s "$DIR" -d input --account-name "$ACCOUNT" \
  --auth-mode "$AUTH" --max-connections 16 --only-show-errors -o none
echo "Dépôt terminé. Début du test : $START"

# 3. Suivre la file jusqu'à ce qu'elle soit vide
for _ in $(seq 1 30); do
  n=$(az storage message peek -q inference-requests --account-name "$ACCOUNT" \
        --auth-mode "$AUTH" --num-messages 32 --query 'length(@)' -o tsv 2>/dev/null || echo "?")
  echo "$(date -u +%H:%M:%S)  messages visibles dans la file : $n"
  [ "$n" = "0" ] && break
  sleep 10
done

# 4. Vérifier les sorties
ok=$(az storage blob list -c output --prefix "$TAG" --account-name "$ACCOUNT" --auth-mode "$AUTH" \
       --query 'length(@)' -o tsv --num-results 5000)
echo "Blobs écrits dans output/ pour ce test : $ok (attendu : $N x 4 = 3 JSON + 1 CSV par fichier)"
echo "Analyse : lancer les requêtes de docs/CHARGE.md dans Application Insights (depuis $START)."
rm -rf "$DIR"
