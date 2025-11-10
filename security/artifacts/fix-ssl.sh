#!/bin/bash
# Fix SSL Trust Issue by importing certificate into Java cacerts
# This addresses the issue where Apache HttpClient doesn't use WSO2's truststore config

set -e

echo "============================================"
echo "WSO2 APIM SSL Certificate Fix"
echo "============================================"
echo ""

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

# Configuration
CP_NAMESPACE="apim-cp"
GW_NAMESPACE="apim-gw"
CERT_ALIAS="mbcp-combined-keystore"
KEYSTORE_FILE="./mbcp-combined-keystore.jks"
CERT_FILE="./mbcp-combined-cert.crt"

# Get pod names
echo "Finding pods..."
CP_PODS=$(kubectl get pods -n $CP_NAMESPACE -l deployment=acp-wso2am-acp -o jsonpath='{.items[*].metadata.name}')
GW_PODS=$(kubectl get pods -n $GW_NAMESPACE -l deployment=gw-wso2am-universal-gw -o jsonpath='{.items[*].metadata.name}')

echo -e "${GREEN}Control Plane Pods: $CP_PODS${NC}"
echo -e "${GREEN}Gateway Pods: $GW_PODS${NC}"
echo ""

# Export certificate if not already exported
if [ ! -f "$CERT_FILE" ]; then
    echo "Exporting certificate from keystore..."
    keytool -export \
        -alias $CERT_ALIAS \
        -file $CERT_FILE \
        -keystore $KEYSTORE_FILE \
        -storepass wso2carbon
    echo -e "${GREEN}✓ Certificate exported${NC}"
else
    echo -e "${YELLOW}Certificate file already exists${NC}"
fi
echo ""

# Function to import cert into a pod's Java cacerts
import_cert_to_pod() {
    local POD=$1
    local NAMESPACE=$2
    local POD_TYPE=$3

    echo "----------------------------------------"
    echo "Processing $POD_TYPE pod: $POD"
    echo "----------------------------------------"

    # Copy certificate to pod
    echo "Copying certificate to pod..."
    kubectl cp $CERT_FILE $NAMESPACE/$POD:/tmp/mbcp-cert.crt

    # Find Java installation
    echo "Finding Java installation..."
    JAVA_HOME=$(kubectl exec $POD -n $NAMESPACE -- sh -c 'echo $JAVA_HOME' 2>/dev/null)
    if [ -z "$JAVA_HOME" ]; then
        # Try to find java
        JAVA_HOME=$(kubectl exec $POD -n $NAMESPACE -- sh -c 'dirname $(dirname $(readlink -f $(which java)))' 2>/dev/null)
    fi
    echo "Java Home: $JAVA_HOME"

    CACERTS_PATH="$JAVA_HOME/lib/security/cacerts"
    echo "Cacerts path: $CACERTS_PATH"

    # Check if certificate already exists in cacerts
    echo "Checking if certificate already exists..."
    CERT_EXISTS=$(kubectl exec $POD -n $NAMESPACE -- \
        keytool -list -keystore $CACERTS_PATH -storepass changeit -alias $CERT_ALIAS 2>/dev/null || echo "not found")

    if echo "$CERT_EXISTS" | grep -q "not found"; then
        echo "Certificate not found in cacerts, importing..."

        # Import certificate
        kubectl exec $POD -n $NAMESPACE -- \
            keytool -importcert \
            -alias $CERT_ALIAS \
            -file /tmp/mbcp-cert.crt \
            -keystore $CACERTS_PATH \
            -storepass changeit \
            -noprompt

        echo -e "${GREEN}✓ Certificate imported into Java cacerts${NC}"
    else
        echo -e "${YELLOW}Certificate already exists in cacerts, deleting and re-importing...${NC}"

        # Delete existing
        kubectl exec $POD -n $NAMESPACE -- \
            keytool -delete \
            -alias $CERT_ALIAS \
            -keystore $CACERTS_PATH \
            -storepass changeit

        # Re-import
        kubectl exec $POD -n $NAMESPACE -- \
            keytool -importcert \
            -alias $CERT_ALIAS \
            -file /tmp/mbcp-cert.crt \
            -keystore $CACERTS_PATH \
            -storepass changeit \
            -noprompt

        echo -e "${GREEN}✓ Certificate re-imported${NC}"
    fi

    # Clean up temp file
    kubectl exec $POD -n $NAMESPACE -- rm -f /tmp/mbcp-cert.crt

    echo -e "${GREEN}✓ $POD_TYPE pod $POD processed${NC}"
    echo ""
}

# Process Control Plane pods
echo "============================================"
echo "Processing Control Plane Pods"
echo "============================================"
for POD in $CP_PODS; do
    import_cert_to_pod "$POD" "$CP_NAMESPACE" "Control Plane"
done

# Process Gateway pods
echo "============================================"
echo "Processing Gateway Pods"
echo "============================================"
for POD in $GW_PODS; do
    import_cert_to_pod "$POD" "$GW_NAMESPACE" "Gateway"
done

echo "============================================"
echo "Certificate Import Complete"
echo "============================================"
echo ""
echo -e "${YELLOW}IMPORTANT: The certificates have been imported into the running pods.${NC}"
echo -e "${YELLOW}However, these changes are NOT persistent across pod restarts.${NC}"
echo ""
echo "To make this permanent, you need to:"
echo "1. Build a custom Docker image with the certificate pre-imported"
echo "2. OR use an init container to import the certificate on pod startup"
echo "3. OR add a post-start hook to import the certificate"
echo ""
echo "Testing the fix..."
echo "Wait 10 seconds for the application to reload (if it does)..."
sleep 10

echo ""
echo "Please test your API calls now. If the SSL error persists, try:"
echo "1. Restart the gateway pods: kubectl delete pod -n apim-gw -l deployment=gw-wso2am-universal-gw"
echo "2. Check the gateway logs: kubectl logs -n apim-gw -l deployment=gw-wso2am-universal-gw --tail=50"
echo ""
echo "============================================"
echo "Fix Script Complete"
echo "============================================"
