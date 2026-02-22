#!/usr/bin/env bash
set -euo pipefail

# Spring PetClinic Microservices — Automated Deployment Script
# Uses MicroFoundry (mf push) to deploy all services to a Kind cluster

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
PETCLINIC_DIR="${PROJECT_DIR}/petclinic"
CLUSTER_NAME="mf-petclinic"
NAMESPACE="microfoundry"

# Ordered list of services (deployment order matters)
INFRA_SERVICES=("config-server" "discovery-server")
APP_SERVICES=("customers-service" "vets-service" "visits-service")
GATEWAY_SERVICES=("api-gateway" "admin-server")

log() { echo "==> $*"; }
err() { echo "ERROR: $*" >&2; exit 1; }

check_prerequisites() {
  for cmd in docker kind kubectl helm mf; do
    command -v "$cmd" >/dev/null 2>&1 || err "$cmd is not installed"
  done
  kind get clusters 2>/dev/null | grep -q "^${CLUSTER_NAME}$" || err "Kind cluster '${CLUSTER_NAME}' not found. Create it first."
  kubectl get ns "$NAMESPACE" >/dev/null 2>&1 || err "Namespace '${NAMESPACE}' not found. Install MicroFoundry first."
}

build_and_load() {
  local name="$1"
  local image="microfoundry/${name}:latest"
  log "Building image: ${image}"
  docker build -t "$image" "${PETCLINIC_DIR}/${name}/"
  log "Loading image into Kind cluster: ${image}"
  kind load docker-image "$image" --name "$CLUSTER_NAME"
}

deploy_service() {
  local name="$1"
  local timeout="${2:-180}"
  log "Deploying ${name} with mf push..."
  mf push --path "${PETCLINIC_DIR}/${name}/"

  # Remove rewrite-target annotation (MF adds it but it breaks path routing)
  kubectl annotate ingress "$name" -n "$NAMESPACE" \
    nginx.ingress.kubernetes.io/rewrite-target- 2>/dev/null || true

  log "Waiting for ${name} to be ready (timeout: ${timeout}s)..."
  kubectl wait --for=condition=available "deployment/${name}" \
    -n "$NAMESPACE" --timeout="${timeout}s" || {
    echo "WARNING: ${name} did not become ready within ${timeout}s"
    echo "Check logs: kubectl logs deployment/${name} -n ${NAMESPACE}"
    return 1
  }
  log "${name} is ready!"
}

deploy_group() {
  local timeout="$1"
  shift
  local services=("$@")
  for svc in "${services[@]}"; do
    build_and_load "$svc"
    deploy_service "$svc" "$timeout"

    # Increase memory for services that need it (Spring Boot apps are memory-hungry)
    kubectl patch deployment "$svc" -n "$NAMESPACE" --type json -p '[
      {"op": "replace", "path": "/spec/template/spec/containers/0/resources/limits/memory", "value": "768Mi"},
      {"op": "replace", "path": "/spec/template/spec/containers/0/resources/requests/memory", "value": "384Mi"}
    ]' 2>/dev/null || true

    echo ""
  done
}

main() {
  log "Starting PetClinic deployment..."
  check_prerequisites

  log "=== Phase 1: Infrastructure Services ==="
  deploy_group 240 "${INFRA_SERVICES[@]}"

  log "=== Phase 2: Application Services ==="
  deploy_group 180 "${APP_SERVICES[@]}"

  log "=== Phase 3: Gateway & Admin ==="
  deploy_group 180 "${GATEWAY_SERVICES[@]}"

  log "=== Deployment Complete ==="
  echo ""
  log "Checking deployed apps..."
  mf apps || true
  echo ""
  log "All services deployed! Access the app at:"
  echo "  Web UI:   http://api-gateway.cf-local.dev/"
  echo "  Eureka:   http://discovery-server.cf-local.dev/"
  echo "  Admin:    http://admin-server.cf-local.dev/"
  echo ""
  echo "NOTE: Make sure /etc/hosts contains:"
  echo "  127.0.0.1 config-server.cf-local.dev discovery-server.cf-local.dev customers-service.cf-local.dev vets-service.cf-local.dev visits-service.cf-local.dev api-gateway.cf-local.dev admin-server.cf-local.dev"
}

main "$@"
