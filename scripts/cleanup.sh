#!/usr/bin/env bash
set -euo pipefail

# Spring PetClinic — Cleanup Script
# Tears down the Kind cluster and removes local artifacts

CLUSTER_NAME="mf-petclinic"

log() { echo "==> $*"; }

log "Deleting Kind cluster '${CLUSTER_NAME}'..."
kind delete cluster --name "$CLUSTER_NAME" 2>/dev/null && \
  log "Cluster deleted." || \
  log "Cluster '${CLUSTER_NAME}' not found (already deleted?)."

log "Removing local Docker images..."
SERVICES=("config-server" "discovery-server" "customers-service" "vets-service" "visits-service" "api-gateway" "admin-server")
for svc in "${SERVICES[@]}"; do
  docker rmi "microfoundry/${svc}:latest" 2>/dev/null || true
done
log "Docker images removed."

log "Pruning dangling images..."
docker image prune -f 2>/dev/null || true

log "Cleanup complete!"
echo ""
echo "To also remove the MicroFoundry CLI config:"
echo "  rm -rf ~/.mf"
echo ""
echo "To remove the mf binary:"
echo "  sudo rm /usr/local/bin/mf"
