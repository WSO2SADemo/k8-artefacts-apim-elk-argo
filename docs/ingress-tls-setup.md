# NGINX Ingress Controller - TLS Certificate Setup

## Current Situation

You are using **NGINX Ingress Controller** (confirmed by the following):

- Controller: `ingress-nginx-controller` running in `ingress-nginx` namespace
- Image: `registry.k8s.io/ingress-nginx/controller:v1.14.0`
- LoadBalancer IP: `4.150.126.28`
- IngressClass: `nginx`

Currently, your ingresses show a **"Kubernetes Ingress Controller Fake Certificate"** because no TLS certificate secret is configured. This is NGINX's default behavior.

## Verification Commands

### Check NGINX Ingress Controller Status
```bash
# Check controller pods
kubectl get pods -n ingress-nginx

# Check controller service and external IP
kubectl get svc -n ingress-nginx

# Check ingress classes
kubectl get ingressclass

# View controller image
kubectl get deployment -n ingress-nginx ingress-nginx-controller -o jsonpath='{.spec.template.spec.containers[0].image}'
```

### Check Your Ingresses
```bash
# Control Plane ingress
kubectl get ingress -n apim-cp
kubectl describe ingress acp-wso2am-acp-ingress -n apim-cp

# Gateway ingresses
kubectl get ingress -n apim-gw
kubectl describe ingress gw-wso2am-universal-gw-ingress -n apim-gw
```

### Check TLS Configuration
```bash
# Check if TLS secret is configured
kubectl get ingress acp-wso2am-acp-ingress -n apim-cp -o yaml | grep -A 5 "tls:"

# List secrets in namespace
kubectl get secrets -n apim-cp
kubectl get secrets -n apim-gw
```

## Why You See "Fake Certificate"

Your ingress has TLS enabled but **no secretName specified**:

```yaml
spec:
  tls:
  - hosts:
    - mbcp.am.wso2.com
    # secretName: <-- MISSING!
```

NGINX Ingress Controller automatically provides a self-signed certificate:
- **Common Name**: Kubernetes Ingress Controller Fake Certificate
- **Organisation**: Acme Co
- **Purpose**: Allow HTTPS to work immediately for testing

This is **NGINX-specific behavior**, not the Azure default controller.

---

## Solution Options

### Option 1: Create Self-Signed Certificate (Development/Testing)

#### Step 1: Generate Certificate

```bash
# Create self-signed certificate for Control Plane
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout cp-tls.key \
  -out cp-tls.crt \
  -subj "/CN=mbcp.am.wso2.com/O=WSO2"

# Create self-signed certificate for Gateway
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout gw-tls.key \
  -out gw-tls.crt \
  -subj "/CN=mbcp.gw.wso2.com/O=WSO2"

# Certificate for WebSocket (if needed)
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout websocket-tls.key \
  -out websocket-tls.crt \
  -subj "/CN=websocket.wso2.com/O=WSO2"
```

#### Step 2: Create Kubernetes Secrets

```bash
# Control Plane certificate
kubectl create secret tls acp-tls-secret \
  --cert=cp-tls.crt \
  --key=cp-tls.key \
  -n apim-cp

# Gateway certificate
kubectl create secret tls gw-tls-secret \
  --cert=gw-tls.crt \
  --key=gw-tls.key \
  -n apim-gw

# WebSocket certificate (if needed)
kubectl create secret tls websocket-tls-secret \
  --cert=websocket-tls.crt \
  --key=websocket-tls.key \
  -n apim-gw

# Verify secrets created
kubectl get secrets -n apim-cp | grep tls
kubectl get secrets -n apim-gw | grep tls
```

#### Step 3: Update Ingress Resources

**Control Plane Ingress:**
```bash
kubectl edit ingress acp-wso2am-acp-ingress -n apim-cp
```

Add the secret name:
```yaml
spec:
  ingressClassName: nginx
  tls:
  - hosts:
    - mbcp.am.wso2.com
    secretName: acp-tls-secret  # <-- Add this line
  rules:
  - host: mbcp.am.wso2.com
    # ... rest of config
```

**Gateway Ingress:**
```bash
kubectl edit ingress gw-wso2am-universal-gw-ingress -n apim-gw
```

Add the secret name:
```yaml
spec:
  ingressClassName: nginx
  tls:
  - hosts:
    - mbcp.gw.wso2.com
    secretName: gw-tls-secret  # <-- Add this line
  rules:
  - host: mbcp.gw.wso2.com
    # ... rest of config
```

#### Step 4: Verify Certificate Change

```bash
# Wait a few seconds for ingress to reload
sleep 5

# Check certificate via openssl
echo | openssl s_client -servername mbcp.am.wso2.com -connect 4.150.126.28:443 2>/dev/null | openssl x509 -noout -subject -issuer

# Expected output:
# subject=CN = mbcp.am.wso2.com, O = WSO2
# issuer=CN = mbcp.am.wso2.com, O = WSO2
```

---

### Option 2: Use Let's Encrypt with cert-manager (Recommended for Production)

#### Step 1: Install cert-manager

```bash
# Add Jetstack Helm repository
helm repo add jetstack https://charts.jetstack.io
helm repo update

# Install cert-manager
kubectl create namespace cert-manager
helm install cert-manager jetstack/cert-manager \
  --namespace cert-manager \
  --version v1.13.0 \
  --set installCRDs=true

# Verify installation
kubectl get pods -n cert-manager
```

#### Step 2: Create ClusterIssuer

Create a file `letsencrypt-issuer.yaml`:

```yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: letsencrypt-prod
spec:
  acme:
    # Production Let's Encrypt server
    server: https://acme-v02.api.letsencrypt.org/directory
    email: your-email@example.com  # <-- Change this
    privateKeySecretRef:
      name: letsencrypt-prod
    solvers:
    - http01:
        ingress:
          class: nginx
---
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: letsencrypt-staging
spec:
  acme:
    # Staging server (for testing)
    server: https://acme-staging-v02.api.letsencrypt.org/directory
    email: your-email@example.com  # <-- Change this
    privateKeySecretRef:
      name: letsencrypt-staging
    solvers:
    - http01:
        ingress:
          class: nginx
```

Apply the issuer:
```bash
kubectl apply -f letsencrypt-issuer.yaml

# Verify
kubectl get clusterissuer
```

#### Step 3: Update Ingresses to Use cert-manager

**Control Plane Ingress:**
```bash
kubectl edit ingress acp-wso2am-acp-ingress -n apim-cp
```

Add cert-manager annotations:
```yaml
metadata:
  annotations:
    # Existing annotations...
    cert-manager.io/cluster-issuer: letsencrypt-prod  # <-- Add this
spec:
  ingressClassName: nginx
  tls:
  - hosts:
    - mbcp.am.wso2.com
    secretName: acp-letsencrypt-cert  # <-- cert-manager will create this
  rules:
  - host: mbcp.am.wso2.com
    # ... rest of config
```

**Gateway Ingress:**
```bash
kubectl edit ingress gw-wso2am-universal-gw-ingress -n apim-gw
```

```yaml
metadata:
  annotations:
    # Existing annotations...
    cert-manager.io/cluster-issuer: letsencrypt-prod  # <-- Add this
spec:
  ingressClassName: nginx
  tls:
  - hosts:
    - mbcp.gw.wso2.com
    secretName: gw-letsencrypt-cert  # <-- cert-manager will create this
  rules:
  - host: mbcp.gw.wso2.com
    # ... rest of config
```

#### Step 4: Monitor Certificate Creation

```bash
# Watch certificate creation
kubectl get certificate -n apim-cp -w
kubectl get certificate -n apim-gw -w

# Check certificate details
kubectl describe certificate -n apim-cp
kubectl describe certificate -n apim-gw

# View cert-manager logs if issues
kubectl logs -n cert-manager -l app=cert-manager -f
```

#### Step 5: Verify Let's Encrypt Certificate

```bash
# Check certificate via openssl
echo | openssl s_client -servername mbcp.am.wso2.com -connect 4.150.126.28:443 2>/dev/null | openssl x509 -noout -subject -issuer

# Expected output:
# subject=CN = mbcp.am.wso2.com
# issuer=C = US, O = Let's Encrypt, CN = R3
```

---

### Option 3: Use Azure Key Vault Certificate (Enterprise)

If you have certificates stored in Azure Key Vault:

#### Step 1: Install CSI Driver

```bash
# Add Azure CSI Driver Helm repo
helm repo add csi-secrets-store-provider-azure https://azure.github.io/secrets-store-csi-driver-provider-azure/charts
helm repo update

# Install CSI driver
helm install csi-secrets-store-provider-azure/csi-secrets-store-provider-azure \
  --generate-name \
  --namespace kube-system \
  --set secrets-store-csi-driver.syncSecret.enabled=true
```

#### Step 2: Create SecretProviderClass

Create `azure-keyvault-secret-provider.yaml`:

```yaml
apiVersion: secrets-store.csi.x-k8s.io/v1
kind: SecretProviderClass
metadata:
  name: azure-kvname-cp
  namespace: apim-cp
spec:
  provider: azure
  secretObjects:
  - secretName: acp-tls-secret
    type: kubernetes.io/tls
    data:
    - objectName: cp-cert
      key: tls.crt
    - objectName: cp-key
      key: tls.key
  parameters:
    usePodIdentity: "false"
    useVMManagedIdentity: "true"
    userAssignedIdentityID: "<YOUR_MANAGED_IDENTITY_CLIENT_ID>"
    keyvaultName: "<YOUR_KEYVAULT_NAME>"
    objects: |
      array:
        - |
          objectName: cp-cert
          objectType: cert
        - |
          objectName: cp-key
          objectType: secret
    tenantId: "<YOUR_TENANT_ID>"
```

Apply and configure:
```bash
kubectl apply -f azure-keyvault-secret-provider.yaml

# Update ingress to use secret
kubectl edit ingress acp-wso2am-acp-ingress -n apim-cp
# Set secretName: acp-tls-secret
```

---

## Comparison: NGINX vs Azure Default Ingress Controller

| Feature | NGINX Ingress Controller (Your Setup) | Azure Application Gateway Ingress Controller |
|---------|---------------------------------------|----------------------------------------------|
| **Provider** | Community (Kubernetes/NGINX) | Azure-managed |
| **Backend** | NGINX pods in cluster | Azure Application Gateway (external) |
| **External IP** | LoadBalancer service IP (4.150.126.28) | Application Gateway frontend IP |
| **Cost** | Free (just pod resources) | Azure charges for Application Gateway |
| **IngressClass** | `nginx` | `azure/application-gateway` |
| **Default Cert** | "Kubernetes Ingress Controller Fake Certificate" | Azure-managed certificate |
| **TLS Termination** | At NGINX pod | At Application Gateway |
| **Features** | Full NGINX capabilities | Limited to Azure AG features |
| **Flexibility** | High (custom configs) | Limited (Azure managed) |

### How to Check Which One You're Using:

```bash
# Check ingress class in use
kubectl get ingressclass

# If you see:
# - nginx (k8s.io/ingress-nginx) → You're using NGINX ✅ (your case)
# - azure/application-gateway → You're using Azure default

# Check what's responding to your requests
curl -kI https://4.150.126.28
# Look for "Server:" header
# - nginx → NGINX Ingress Controller
# - Azure Application Gateway → Azure default
```

---

## Troubleshooting

### Certificate Not Updating

```bash
# Force ingress controller to reload
kubectl delete pod -n ingress-nginx -l app.kubernetes.io/name=ingress-nginx

# Check ingress controller logs
kubectl logs -n ingress-nginx -l app.kubernetes.io/name=ingress-nginx --tail=50 -f
```

### cert-manager Certificate Issues

```bash
# Check certificate status
kubectl describe certificate <cert-name> -n <namespace>

# Check certificate request
kubectl get certificaterequest -n <namespace>
kubectl describe certificaterequest <request-name> -n <namespace>

# Check cert-manager logs
kubectl logs -n cert-manager -l app=cert-manager --tail=100
```

### Let's Encrypt Rate Limits

Let's Encrypt has rate limits:
- 50 certificates per registered domain per week
- Use **staging issuer** for testing first
- Switch to production issuer once working

```bash
# Test with staging first
cert-manager.io/cluster-issuer: letsencrypt-staging

# Once working, switch to production
cert-manager.io/cluster-issuer: letsencrypt-prod
```

---

## Summary

1. **You ARE using NGINX Ingress Controller** (not Azure default)
2. The "Fake Certificate" is NGINX's default when no TLS secret is provided
3. To fix: Add a proper certificate using one of the three options above
4. **Recommended for production**: Option 2 (Let's Encrypt with cert-manager)
5. **Quick fix for testing**: Option 1 (Self-signed certificate)

## Next Steps

1. Choose a certificate option based on your environment
2. Create the certificate secret
3. Update your ingress resources to reference the secret
4. Verify the new certificate is being served
5. Update your documentation

---

**Related Documentation:**
- [NGINX Ingress Controller](https://kubernetes.github.io/ingress-nginx/)
- [cert-manager Documentation](https://cert-manager.io/docs/)
- [Let's Encrypt](https://letsencrypt.org/docs/)
