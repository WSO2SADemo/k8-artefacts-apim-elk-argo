#!/bin/bash

# ========================================
# FIX TRUSTSTORES - Recreate with proper cross-trust
# ========================================

set -e

SECURITY_DIR="/Users/minura/SA-Team/POCs/MBCP/security"
GW_DIR="$SECURITY_DIR/gw"
CP_DIR="$SECURITY_DIR/cp"
WSO2_DEFAULT_TRUSTSTORE="/Users/minura/SA-Team/POCs/MBCP/packs/wso2am-4.6.0/repository/resources/security/client-truststore.jks"

cd "$SECURITY_DIR"

echo "================================================"
echo "Recreating Gateway TrustStore"
echo "================================================"

# Delete old Gateway truststore
rm -f "$GW_DIR/client-truststore.jks"

# Start with fresh WSO2 default truststore (contains all standard CA certs)
echo "Copying default WSO2 truststore..."
cp "$WSO2_DEFAULT_TRUSTSTORE" "$GW_DIR/client-truststore.jks"

# Add Control Plane certificate to Gateway truststore
echo "Adding Control Plane certificate to Gateway truststore..."
keytool -importcert \
  -alias control-plane \
  -file "$CP_DIR/control-cert.crt" \
  -keystore "$GW_DIR/client-truststore.jks" \
  -storepass wso2carbon \
  -noprompt

echo "✓ Gateway truststore created - has default CAs + Control Plane cert"
echo ""

echo "================================================"
echo "Recreating Control Plane TrustStore"
echo "================================================"

# Delete old Control Plane truststore
rm -f "$CP_DIR/client-truststore.jks"

# Start with fresh WSO2 default truststore (contains all standard CA certs)
echo "Copying default WSO2 truststore..."
cp "$WSO2_DEFAULT_TRUSTSTORE" "$CP_DIR/client-truststore.jks"

# Add Gateway certificate to Control Plane truststore
echo "Adding Gateway certificate to Control Plane truststore..."
keytool -importcert \
  -alias gateway \
  -file "$GW_DIR/gateway-cert.crt" \
  -keystore "$CP_DIR/client-truststore.jks" \
  -storepass wso2carbon \
  -noprompt

# Control Plane also trusts itself (for internal communication)
echo "Adding Control Plane's own certificate to its truststore..."
keytool -importcert \
  -alias control-plane \
  -file "$CP_DIR/control-cert.crt" \
  -keystore "$CP_DIR/client-truststore.jks" \
  -storepass wso2carbon \
  -noprompt

echo "✓ Control Plane truststore created - has default CAs + Gateway cert + CP's own cert"
echo ""

echo "================================================"
echo "Verifying TrustStores"
echo "================================================"

echo ""
echo "Gateway TrustStore - Custom Certificates:"
keytool -list -keystore "$GW_DIR/client-truststore.jks" -storepass wso2carbon | grep -A 2 "control-plane"

echo ""
echo "Control Plane TrustStore - Custom Certificates:"
keytool -list -keystore "$CP_DIR/client-truststore.jks" -storepass wso2carbon | grep -A 2 -E "(gateway|control-plane)"

echo ""
echo "Total certificate count:"
echo -n "  Gateway truststore:       "
keytool -list -keystore "$GW_DIR/client-truststore.jks" -storepass wso2carbon 2>/dev/null | grep "Your keystore contains" || echo "Counting..."
echo -n "  Control Plane truststore: "
keytool -list -keystore "$CP_DIR/client-truststore.jks" -storepass wso2carbon 2>/dev/null | grep "Your keystore contains" || echo "Counting..."

echo ""
echo "================================================"
echo "Deploying to Kubernetes"
echo "================================================"

# Delete old secrets
kubectl delete secret apim-keystore-secret -n apim-cp --ignore-not-found=true
kubectl delete secret apim-keystore-secret -n apim-gw --ignore-not-found=true

# Create Gateway secret (keystore + truststore)
echo "Creating secret in apim-gw namespace..."
kubectl create secret generic apim-keystore-secret \
  --from-file=gateway-keystore.jks="$GW_DIR/gateway-keystore.jks" \
  --from-file=client-truststore.jks="$GW_DIR/client-truststore.jks" \
  -n apim-gw

# Create Control Plane secret (keystore + truststore)
echo "Creating secret in apim-cp namespace..."
kubectl create secret generic apim-keystore-secret \
  --from-file=control-keystore.jks="$CP_DIR/control-keystore.jks" \
  --from-file=client-truststore.jks="$CP_DIR/client-truststore.jks" \
  -n apim-cp

echo ""
echo "Verifying Kubernetes secrets..."
kubectl get secret apim-keystore-secret -n apim-gw -o jsonpath='{.data}' | jq 'keys'
kubectl get secret apim-keystore-secret -n apim-cp -o jsonpath='{.data}' | jq 'keys'

echo ""
echo "================================================"
echo "Restarting Pods"
echo "================================================"

kubectl rollout restart deployment -n apim-cp
kubectl rollout restart deployment -n apim-gw

echo ""
echo "Waiting for rollout to complete..."
kubectl rollout status deployment -n apim-cp --timeout=300s
kubectl rollout status deployment -n apim-gw --timeout=300s

echo ""
echo "================================================"
echo "✓ TrustStores Fixed and Deployed!"
echo "================================================"
echo ""
echo "Monitor the logs:"
echo "  Gateway:       kubectl logs -n apim-gw -l app=gw-wso2am-universal-gw -f"
echo "  Control Plane: kubectl logs -n apim-cp -l app=acp-wso2am-acp -f"
