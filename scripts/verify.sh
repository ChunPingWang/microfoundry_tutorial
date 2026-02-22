#!/usr/bin/env bash
set -euo pipefail

# Spring PetClinic — End-to-End Verification Script
# Uses --resolve to bypass /etc/hosts if not configured

NAMESPACE="microfoundry"
DOMAIN="cf-local.dev"
RESOLVE_OPTS="--resolve api-gateway.${DOMAIN}:80:127.0.0.1 --resolve discovery-server.${DOMAIN}:80:127.0.0.1 --resolve admin-server.${DOMAIN}:80:127.0.0.1"
PASS=0
FAIL=0

log() { echo "==> $*"; }
pass() { echo "  PASS: $*"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $*"; FAIL=$((FAIL + 1)); }

echo "=========================================="
echo "  PetClinic Deployment Verification"
echo "=========================================="
echo ""

# Check mf apps
log "Checking mf apps..."
SERVICES=("config-server" "discovery-server" "customers-service" "vets-service" "visits-service" "api-gateway" "admin-server")
MF_OUTPUT=$(mf apps 2>/dev/null || echo "")
for svc in "${SERVICES[@]}"; do
  if echo "$MF_OUTPUT" | grep -q "${svc}.*started.*1/1"; then
    pass "${svc} is started (1/1)"
  else
    fail "${svc} is NOT started"
  fi
done
echo ""

# Check all pods are running
log "Checking pod status..."
for svc in "${SERVICES[@]}"; do
  status=$(kubectl get deployment "$svc" -n "$NAMESPACE" -o jsonpath='{.status.availableReplicas}' 2>/dev/null || echo "0")
  if [[ "${status:-0}" -ge 1 ]]; then
    pass "$svc deployment available (replicas: $status)"
  else
    fail "$svc deployment NOT available"
  fi
done
echo ""

# Check API Gateway endpoints
log "Testing API Gateway endpoints..."

HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" --resolve "api-gateway.${DOMAIN}:80:127.0.0.1" "http://api-gateway.${DOMAIN}/" --max-time 10 2>/dev/null || echo "000")
if [[ "$HTTP_CODE" == "200" ]]; then
  pass "API Gateway Web UI returned 200"
else
  fail "API Gateway Web UI returned $HTTP_CODE (expected 200)"
fi

HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" --resolve "api-gateway.${DOMAIN}:80:127.0.0.1" "http://api-gateway.${DOMAIN}/api/customer/owners" --max-time 10 2>/dev/null || echo "000")
if [[ "$HTTP_CODE" == "200" ]]; then
  pass "GET /api/customer/owners returned 200"
else
  fail "GET /api/customer/owners returned $HTTP_CODE (expected 200)"
fi

HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" --resolve "api-gateway.${DOMAIN}:80:127.0.0.1" "http://api-gateway.${DOMAIN}/api/vet/vets" --max-time 10 2>/dev/null || echo "000")
if [[ "$HTTP_CODE" == "200" ]]; then
  pass "GET /api/vet/vets returned 200"
else
  fail "GET /api/vet/vets returned $HTTP_CODE (expected 200)"
fi
echo ""

# Check Eureka registrations
log "Checking Eureka registrations..."
EUREKA_RESPONSE=$(curl -s --resolve "discovery-server.${DOMAIN}:80:127.0.0.1" -H "Accept: application/json" "http://discovery-server.${DOMAIN}/eureka/apps" --max-time 10 2>/dev/null || echo "{}")
for svc in "API-GATEWAY" "CUSTOMERS-SERVICE" "VETS-SERVICE" "VISITS-SERVICE" "ADMIN-SERVER"; do
  if echo "$EUREKA_RESPONSE" | grep -q "$svc"; then
    pass "$svc registered in Eureka"
  else
    fail "$svc NOT registered in Eureka"
  fi
done
echo ""

# Check Discovery Server UI
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" --resolve "discovery-server.${DOMAIN}:80:127.0.0.1" "http://discovery-server.${DOMAIN}/" --max-time 10 2>/dev/null || echo "000")
if [[ "$HTTP_CODE" == "200" ]]; then
  pass "Discovery Server UI returned 200"
else
  fail "Discovery Server UI returned $HTTP_CODE (expected 200)"
fi

# Check Admin Server UI
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" --resolve "admin-server.${DOMAIN}:80:127.0.0.1" "http://admin-server.${DOMAIN}/" --max-time 10 2>/dev/null || echo "000")
if [[ "$HTTP_CODE" == "200" ]]; then
  pass "Admin Server UI returned 200"
else
  fail "Admin Server UI returned $HTTP_CODE (expected 200)"
fi
echo ""

# Summary
echo "=========================================="
echo "  Results: ${PASS} passed, ${FAIL} failed"
echo "=========================================="

if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
