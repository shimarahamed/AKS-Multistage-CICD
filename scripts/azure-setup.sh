#!/usr/bin/env bash
# One-time Azure bootstrap for the pipeline project.
# Creates: resource group, ACR (Basic), AKS (1 node B2s), Key Vault + secrets.
set -euo pipefail

LOCATION="uaenorth"                    # change to your region
RG="rg-aks-cicd-demo"
ACR="acrcicddemo$RANDOM"               # must be globally unique
AKS="aks-cicd-demo"
KV="kv-cicd-demo-$RANDOM"              # must be globally unique
SLACK_WEBHOOK="${SLACK_WEBHOOK:?Set SLACK_WEBHOOK env var first}"

az group create -n "$RG" -l "$LOCATION"

az acr create -n "$ACR" -g "$RG" --sku Basic

az aks create -n "$AKS" -g "$RG" \
  --node-count 1 \
  --node-vm-size Standard_B2s \
  --attach-acr "$ACR" \
  --generate-ssh-keys \
  --tier free

az keyvault create -n "$KV" -g "$RG" -l "$LOCATION" --enable-rbac-authorization false

az keyvault secret set --vault-name "$KV" -n slack-webhook-url --value "$SLACK_WEBHOOK"
az keyvault secret set --vault-name "$KV" -n acr-name --value "$ACR"

echo ""
echo "=== Done. Record these for your Azure DevOps variable group 'aks-cicd-common' ==="
echo "resourceGroup:   $RG"
echo "aksClusterName:  $AKS"
echo "keyVaultName:    $KV"
echo "ACR:             $ACR.azurecr.io"
