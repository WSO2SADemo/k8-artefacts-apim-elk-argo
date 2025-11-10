#!/bin/bash
# SSL Certificate Diagnostic Script for WSO2 APIM Gateway/Control Plane
# This script helps identify SSL trust issues between Gateway and Control Plane

set -e

echo "============================================"
echo "WSO2 APIM SSL Certificate Diagnostics"
echo "============================================"
echo ""

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Namespaces
CP_NAMESPACE="apim-cp"
GW_NAMESPACE="apim-gw"

# Get pod names
echo "Finding pods..."
CP_POD=$(kubectl get pods -n $CP_NAMESPACE -l deployment=acp-wso2am-acp -o jsonpath='{.items[0].metadata.name}')
GW_POD=$(kubectl get pods -n $GW_NAMESPACE -l deployment=gw-wso2am-universal-gw -o jsonpath='{.items[0].metadata.name}')

if [ -z "$CP_POD" ]; then
    echo -e "${RED}ERROR: No Control Plane pod found${NC}"
    exit 1
fi

if [ -z "$GW_POD" ]; then
    echo -e "${RED}ERROR: No Gateway pod found${NC}"
    exit 1
fi

echo -e "${GREEN}Control Plane Pod: $CP_POD${NC}"
echo -e "${GREEN}Gateway Pod: $GW_POD${NC}"
echo ""

# Create temp directory for diagnostics
DIAG_DIR="./ssl-diagnostics-$(date +%Y%m%d-%H%M%S)"
mkdir -p $DIAG_DIR
echo "Diagnostic files will be saved to: $DIAG_DIR"
echo ""

# ============================================
# 1. VERIFY SECRETS
# ============================================
echo "============================================"
echo "1. Verifying Kubernetes Secrets"
echo "============================================"

echo "Checking Control Plane secret..."
kubectl get secret apim-keystore-secret -n $CP_NAMESPACE -o jsonpath='{.data}' | jq 'keys' > $DIAG_DIR/cp-secret-keys.json
echo -e "${GREEN}✓ Control Plane secret keys saved${NC}"

echo "Checking Gateway secret..."
kubectl get secret apim-keystore-secret -n $GW_NAMESPACE -o jsonpath='{.data}' | jq 'keys' > $DIAG_DIR/gw-secret-keys.json
echo -e "${GREEN}✓ Gateway secret keys saved${NC}"

# Extract keystores from secrets
echo "Extracting keystores from secrets..."
kubectl get secret apim-keystore-secret -n $CP_NAMESPACE -o jsonpath='{.data.mbcp-combined-keystore\.jks}' | base64 -d > $DIAG_DIR/cp-secret-keystore.jks
kubectl get secret apim-keystore-secret -n $CP_NAMESPACE -o jsonpath='{.data.client-truststore\.jks}' | base64 -d > $DIAG_DIR/cp-secret-truststore.jks
kubectl get secret apim-keystore-secret -n $GW_NAMESPACE -o jsonpath='{.data.mbcp-combined-keystore\.jks}' | base64 -d > $DIAG_DIR/gw-secret-keystore.jks
kubectl get secret apim-keystore-secret -n $GW_NAMESPACE -o jsonpath='{.data.client-truststore\.jks}' | base64 -d > $DIAG_DIR/gw-secret-truststore.jks
echo -e "${GREEN}✓ Keystores extracted from secrets${NC}"
echo ""

# ============================================
# 2. VERIFY CERTIFICATES IN SECRETS
# ============================================
echo "============================================"
echo "2. Analyzing Certificates in Secrets"
echo "============================================"

echo "Control Plane Keystore (from secret):"
keytool -list -v -keystore $DIAG_DIR/cp-secret-keystore.jks -storepass wso2carbon -alias mbcp-combined-keystore 2>/dev/null | grep -A 10 "Owner:\|Issuer:\|Serial number:\|Valid from:\|SubjectAlternativeName" > $DIAG_DIR/cp-keystore-cert.txt
cat $DIAG_DIR/cp-keystore-cert.txt
echo ""

echo "Gateway Truststore (from secret) - Looking for mbcp-combined-keystore alias:"
keytool -list -v -keystore $DIAG_DIR/gw-secret-truststore.jks -storepass wso2carbon 2>/dev/null | grep -A 15 "Alias name: mbcp-combined-keystore" > $DIAG_DIR/gw-truststore-cert.txt
if [ -s $DIAG_DIR/gw-truststore-cert.txt ]; then
    cat $DIAG_DIR/gw-truststore-cert.txt
    echo -e "${GREEN}✓ Certificate found in truststore${NC}"
else
    echo -e "${RED}✗ Certificate NOT found in truststore!${NC}"
fi
echo ""

# ============================================
# 3. VERIFY CERTIFICATES IN RUNNING PODS
# ============================================
echo "============================================"
echo "3. Verifying Certificates in Running Pods"
echo "============================================"

echo "Control Plane Pod - Keystore location and info:"
kubectl exec -it $CP_POD -n $CP_NAMESPACE -- ls -lh /home/wso2carbon/wso2-config-volume/repository/resources/security/ 2>/dev/null > $DIAG_DIR/cp-pod-security-dir.txt
cat $DIAG_DIR/cp-pod-security-dir.txt
echo ""

echo "Extracting certificate from Control Plane keystore in pod:"
kubectl exec -it $CP_POD -n $CP_NAMESPACE -- \
  keytool -list -v -keystore /home/wso2carbon/wso2-config-volume/repository/resources/security/mbcp-combined-keystore.jks \
  -storepass wso2carbon -alias mbcp-combined-keystore 2>/dev/null | grep -A 10 "Owner:\|Issuer:\|Serial number:\|Valid from:\|SubjectAlternativeName" > $DIAG_DIR/cp-pod-keystore-cert.txt
cat $DIAG_DIR/cp-pod-keystore-cert.txt
echo ""

echo "Gateway Pod - Truststore location and info:"
kubectl exec -it $GW_POD -n $GW_NAMESPACE -- ls -lh /home/wso2carbon/wso2-config-volume/repository/resources/security/ 2>/dev/null > $DIAG_DIR/gw-pod-security-dir.txt
cat $DIAG_DIR/gw-pod-security-dir.txt
echo ""

echo "Checking if certificate exists in Gateway truststore in pod:"
kubectl exec -it $GW_POD -n $GW_NAMESPACE -- \
  keytool -list -v -keystore /home/wso2carbon/wso2-config-volume/repository/resources/security/client-truststore.jks \
  -storepass wso2carbon 2>/dev/null | grep -A 15 "Alias name: mbcp-combined-keystore" > $DIAG_DIR/gw-pod-truststore-cert.txt
if [ -s $DIAG_DIR/gw-pod-truststore-cert.txt ]; then
    cat $DIAG_DIR/gw-pod-truststore-cert.txt
    echo -e "${GREEN}✓ Certificate found in pod truststore${NC}"
else
    echo -e "${RED}✗ Certificate NOT found in pod truststore!${NC}"
fi
echo ""

# ============================================
# 4. COMPARE FINGERPRINTS
# ============================================
echo "============================================"
echo "4. Comparing Certificate Fingerprints"
echo "============================================"

echo "Getting CP keystore certificate fingerprint (from secret):"
CP_SECRET_FP=$(keytool -list -v -keystore $DIAG_DIR/cp-secret-keystore.jks -storepass wso2carbon -alias mbcp-combined-keystore 2>/dev/null | grep "SHA256:" | awk '{print $2}')
echo "CP Secret Keystore: $CP_SECRET_FP"

echo "Getting GW truststore certificate fingerprint (from secret):"
GW_SECRET_FP=$(keytool -list -v -keystore $DIAG_DIR/gw-secret-truststore.jks -storepass wso2carbon 2>/dev/null | grep -A 20 "Alias name: mbcp-combined-keystore" | grep "SHA256:" | head -1 | awk '{print $2}')
echo "GW Secret Truststore: $GW_SECRET_FP"

if [ "$CP_SECRET_FP" = "$GW_SECRET_FP" ] && [ -n "$CP_SECRET_FP" ]; then
    echo -e "${GREEN}✓ Fingerprints MATCH in secrets${NC}"
else
    echo -e "${RED}✗ Fingerprints DO NOT MATCH in secrets!${NC}"
fi
echo ""

# ============================================
# 5. TEST SSL CONNECTIVITY
# ============================================
echo "============================================"
echo "5. Testing SSL Connectivity from Gateway to Control Plane"
echo "============================================"

echo "Testing connection to: acp-wso2am-acp-service.apim-cp.svc.cluster.local:9443"
kubectl exec -it $GW_POD -n $GW_NAMESPACE -- \
  timeout 10 openssl s_client -connect acp-wso2am-acp-service.apim-cp.svc.cluster.local:9443 -showcerts </dev/null 2>/dev/null > $DIAG_DIR/ssl-connection-test.txt || true

if grep -q "Verify return code: 0 (ok)" $DIAG_DIR/ssl-connection-test.txt; then
    echo -e "${GREEN}✓ SSL connection successful${NC}"
elif grep -q "Verify return code:" $DIAG_DIR/ssl-connection-test.txt; then
    VERIFY_CODE=$(grep "Verify return code:" $DIAG_DIR/ssl-connection-test.txt)
    echo -e "${RED}✗ SSL verification failed: $VERIFY_CODE${NC}"
else
    echo -e "${YELLOW}⚠ Could not complete SSL test${NC}"
fi

echo "Certificate presented by server:"
grep -A 5 "subject=\|issuer=" $DIAG_DIR/ssl-connection-test.txt 2>/dev/null || echo "Could not extract certificate details"
echo ""

# ============================================
# 6. CHECK MD5 CHECKSUMS
# ============================================
echo "============================================"
echo "6. Comparing MD5 Checksums"
echo "============================================"

echo "Local files vs Secret files:"
if [ -f "./client-truststore.jks" ]; then
    LOCAL_TRUST_MD5=$(md5 -q ./client-truststore.jks 2>/dev/null || md5sum ./client-truststore.jks | awk '{print $1}')
    SECRET_TRUST_MD5=$(md5 -q $DIAG_DIR/gw-secret-truststore.jks 2>/dev/null || md5sum $DIAG_DIR/gw-secret-truststore.jks | awk '{print $1}')
    echo "Local client-truststore.jks: $LOCAL_TRUST_MD5"
    echo "Secret client-truststore.jks: $SECRET_TRUST_MD5"
    if [ "$LOCAL_TRUST_MD5" = "$SECRET_TRUST_MD5" ]; then
        echo -e "${GREEN}✓ Truststore checksums MATCH${NC}"
    else
        echo -e "${RED}✗ Truststore checksums DO NOT MATCH!${NC}"
    fi
else
    echo -e "${YELLOW}⚠ Local client-truststore.jks not found in current directory${NC}"
fi
echo ""

# ============================================
# 7. SUMMARY AND RECOMMENDATIONS
# ============================================
echo "============================================"
echo "7. Summary and Recommendations"
echo "============================================"

echo "Diagnostic files saved to: $DIAG_DIR"
echo ""
echo "Key findings:"
echo ""

# Check if certificate exists in truststore
if [ ! -s $DIAG_DIR/gw-pod-truststore-cert.txt ]; then
    echo -e "${RED}ISSUE FOUND: Certificate NOT in Gateway truststore${NC}"
    echo "Recommendation: Re-import certificate into truststore"
    echo "  1. cd security"
    echo "  2. rm -f client-truststore.jks"
    echo "  3. Run the import command from key-gen.txt (lines 21-26)"
    echo "  4. kubectl delete secret apim-keystore-secret -n apim-gw"
    echo "  5. kubectl create secret generic apim-keystore-secret --from-file=mbcp-combined-keystore.jks --from-file=client-truststore.jks -n apim-gw"
    echo "  6. kubectl delete pod $GW_POD -n apim-gw"
    echo ""
fi

# Check fingerprints
if [ "$CP_SECRET_FP" != "$GW_SECRET_FP" ] || [ -z "$GW_SECRET_FP" ]; then
    echo -e "${RED}ISSUE FOUND: Certificate fingerprints don't match${NC}"
    echo "Recommendation: Re-generate and re-import certificates"
    echo "  1. cd security"
    echo "  2. Follow all steps in key-gen.txt"
    echo ""
fi

# Check local vs secret mismatch
if [ -f "./client-truststore.jks" ] && [ "$LOCAL_TRUST_MD5" != "$SECRET_TRUST_MD5" ]; then
    echo -e "${RED}ISSUE FOUND: Local truststore differs from secret${NC}"
    echo "Recommendation: Update secret with local truststore"
    echo "  1. cd security"
    echo "  2. kubectl delete secret apim-keystore-secret -n apim-gw"
    echo "  3. kubectl create secret generic apim-keystore-secret --from-file=mbcp-combined-keystore.jks --from-file=client-truststore.jks -n apim-gw"
    echo "  4. kubectl delete pod $GW_POD -n apim-gw"
    echo ""
fi

echo "============================================"
echo "Diagnostics Complete"
echo "============================================"
