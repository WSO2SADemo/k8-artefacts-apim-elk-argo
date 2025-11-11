# WSO2 API Manager Control Plane - Deployment on Azure Kubernetes Service

This repository contains the deployment configuration for WSO2 API Manager (APIM) Control Plane on Azure Kubernetes Service (AKS) with Azure MySQL as the backend database.

## Table of Contents

- [Architecture Overview](#architecture-overview)
- [Components](#components)
- [Prerequisites](#prerequisites)
- [Deployment Guide](#deployment-guide)
- [Configuration](#configuration)
- [Access Instructions](#access-instructions)
- [Troubleshooting](#troubleshooting)
- [Security Considerations](#security-considerations)
- [Maintenance](#maintenance)

## Architecture Overview

```
┌──────────────────────────────────────────────────────────────────────────────┐
│                         Kubernetes Cluster (AKS)                             │
│                                                                              │
│  ┌──────────────────────────────────────────────────────────────────┐      │
│  │                    Ingress Controller (NGINX)                     │      │
│  │         Control Plane: mbcp.am.wso2.com (4.150.126.28)           │      │
│  │         Gateway: mbcp.gw.wso2.com (4.150.126.28)                 │      │
│  └─────────────┬─────────────────────────────────┬──────────────────┘      │
│                │ HTTPS (443)                      │ HTTPS (443)             │
│                ▼                                  ▼                          │
│  ┌──────────────────────────────┐   ┌────────────────────────────────┐    │
│  │  acp-wso2am-acp-service      │   │  gw-wso2am-gateway-service     │    │
│  │  ClusterIP: 10.0.121.235     │   │  ClusterIP: 10.0.x.x           │    │
│  │  Port: 9443                   │   │  Ports: 9443, 8243             │    │
│  └──────────┬───────────────────┘   └─────────┬──────────────────────┘    │
│             │                                  │                             │
│  ┌──────────┴─────────┐             ┌─────────┴────────┐                  │
│  │  Control Plane     │             │  Gateway Pods    │                  │
│  │  (apim-cp ns)      │             │  (apim-gw ns)    │                  │
│  │                    │◄────────────┤                  │                  │
│  │  ┌──────┐ ┌──────┐│  Key Mgmt   │  ┌──────────┐   │                  │
│  │  │Pod 1 │ │Pod 2 ││  Throttling │  │ Gateway  │   │                  │
│  │  │      │ │      ││  (9443)     │  │  Pod     │   │                  │
│  │  │APIM  │ │APIM  ││             │  │  APIM    │   │                  │
│  │  │  CP  │ │  CP  ││             │  │  GW      │   │                  │
│  │  └───┬──┘ └───┬──┘│             │  └────┬─────┘   │                  │
│  │      │        │    │             │       │          │                  │
│  │      └────┬───┘    │             │       │          │                  │
│  └───────────┼────────┘             └───────┼──────────┘                  │
│              │                               │                              │
│              │ JDBC/SSL                      │ JDBC/SSL                    │
│              ▼                               ▼                              │
└──────────────┼───────────────────────────────┼──────────────────────────────┘
               │                               │
               │       SSL/TLS Connection      │
               └───────────────┬───────────────┘
                               ▼
                  ┌────────────────────────────┐
                  │   Azure MySQL Database     │
                  │  require_secure_transport  │
                  │         = ON               │
                  │                            │
                  │  - apim_db (API data)      │
                  │  - shared_db (users, etc)  │
                  └────────────────────────────┘
```

### Component Flow

1. **API Management**: Clients access APIs via Gateway at `mbcp.gw.wso2.com`
2. **Gateway → Control Plane**: Gateway communicates with Control Plane for:
   - Key validation and authentication (km.serviceUrl)
   - Rate limiting and throttling (throttling.serviceUrl)
3. **API Creation**: Developers create/publish APIs via Control Plane at `mbcp.am.wso2.com`
4. **Shared Database**: Both Control Plane and Gateway use shared_db for user management

## Components

### Kubernetes Resources

#### Control Plane Resources (`apim-cp` namespace)

| Component | Type | Description |
|-----------|------|-------------|
| **Namespace** | `apim-cp` | Isolated environment for APIM Control Plane |
| **Deployment** | `acp-wso2am-acp-deployment-1` | Primary deployment with 1 replica |
| **Deployment** | `acp-wso2am-acp-deployment-2` | Secondary deployment with 1 replica |
| **Service** | `acp-wso2am-acp-service` | ClusterIP service exposing port 9443 |
| **Ingress** | `acp-wso2am-acp-ingress` | NGINX ingress for external access |

#### Gateway Resources (`apim-gw` namespace)

| Component | Type | Description |
|-----------|------|-------------|
| **Namespace** | `apim-gw` | Isolated environment for APIM Gateway |
| **Deployment** | `gw-wso2am-gateway-deployment` | Gateway deployment |
| **Service** | `gw-wso2am-gateway-service` | ClusterIP service exposing ports 9443, 8243 |
| **Ingress** | `gw-wso2am-gateway-ingress` | NGINX ingress for API traffic |

### Infrastructure

| Resource | Details |
|----------|---------|
| **AKS Cluster** | Azure Kubernetes Service cluster |
| **Azure MySQL** | Flexible Server: `mbcp-mysql-server.mysql.database.azure.com` |
| **Databases** | `apim_db` (API metadata), `shared_db` (user/tenant data) |
| **Load Balancer** | Azure Load Balancer (via NGINX Ingress) |

### High Availability Setup

- **2 Pod Replicas**: Ensures service availability if one pod fails
- **Session Affinity**: Cookie-based sticky sessions maintain user sessions
- **Database Connection Pooling**: Each pod maintains separate connection pools
- **Rolling Updates**: Zero-downtime deployments

## Prerequisites

### Required Tools

```bash
# Kubernetes CLI
kubectl version --client

# Azure CLI
az --version

# Helm (for deployment)
helm version
```

### Required Access

- Azure subscription with AKS cluster access
- Kubernetes cluster context configured
- Azure MySQL Flexible Server provisioned
- NGINX Ingress Controller installed in cluster

### Network Requirements

- Kubernetes cluster can reach Azure MySQL (port 3306)
- External access to Ingress LoadBalancer IP
- DNS resolution for `mbcp.am.wso2.com`

## Deployment Guide

### 1. Verify Prerequisites

```bash
# Connect to AKS cluster
az aks get-credentials --resource-group <RG_NAME> --name <CLUSTER_NAME>

# Verify cluster access
kubectl cluster-info

# Check if namespace exists
kubectl get namespace apim-cp
```

### 2. Configure Database

Ensure Azure MySQL Flexible Server is configured with:

```sql
-- Create databases
CREATE DATABASE apim_db;
CREATE DATABASE shared_db;

-- Create users
CREATE USER 'apimadmin'@'%' IDENTIFIED BY 'ApimAdminP@ss!';
CREATE USER 'sharedadmin'@'%' IDENTIFIED BY 'SharedAdminP@ss!';

-- Grant privileges
GRANT ALL PRIVILEGES ON apim_db.* TO 'apimadmin'@'%';
GRANT ALL PRIVILEGES ON shared_db.* TO 'sharedadmin'@'%';
FLUSH PRIVILEGES;
```

### 3. Deploy WSO2 APIM Control Plane

```bash
# Install using Helm with custom values
helm install acp <WSO2_HELM_CHART> \
  -f acp-min.yaml \
  -n apim-cp \
  --create-namespace

# Monitor deployment
kubectl get pods -n apim-cp -w
```

### 4. Verify Deployment

```bash
# Check pods are running
kubectl get pods -n apim-cp
# Expected: 2 pods in Running state

# Check services
kubectl get svc -n apim-cp
# Expected: ClusterIP services on port 9443

# Check ingress
kubectl get ingress -n apim-cp
# Expected: Ingress with external IP assigned
```

### 5. View Logs

```bash
# Stream logs from pods
kubectl logs -f <POD_NAME> -n apim-cp

# Check for successful startup message:
# "WSO2 Carbon started in XX sec"
```

## Configuration

### Database Configuration ([acp-min.yaml](acp-min.yaml:21-32))

```yaml
databases:
  type: "mysql"
  jdbc:
    driver: "com.mysql.cj.jdbc.Driver"
  apim_db:
    url: "jdbc:mysql://mbcp-mysql-server.mysql.database.azure.com:3306/apim_db?useSSL=false&requireSSL=true&verifyServerCertificate=false&allowPublicKeyRetrieval=true"
    username: "apimadmin@mbcp-mysql-server"
    password: "ApimAdminP@ss!"
  shared_db:
    url: "jdbc:mysql://mbcp-mysql-server.mysql.database.azure.com:3306/shared_db?useSSL=false&requireSSL=true&verifyServerCertificate=false&allowPublicKeyRetrieval=true"
    username: "sharedadmin@mbcp-mysql-server"
    password: "SharedAdminP@ss!"
```

#### JDBC URL Parameters Explained

| Parameter | Value | Purpose |
|-----------|-------|---------|
| `useSSL` | `false` | Legacy parameter (overridden by requireSSL) |
| `requireSSL` | `true` | Enforces SSL/TLS encrypted connection |
| `verifyServerCertificate` | `false` | Skips SSL certificate validation (dev/test) |
| `allowPublicKeyRetrieval` | `true` | Allows fetching public key for authentication |

> **Note**: The `requireSSL=true` parameter ensures encrypted communication with Azure MySQL, which has `require_secure_transport=ON` enabled.

### User Store Configuration ([acp-min.yaml](acp-min.yaml:10-13))

```yaml
userStore:
  type: "database_unique_id"
adminUsername: "admin"
adminPassword: "admin"
```

### Ingress Configuration ([acp-min.yaml](acp-min.yaml:34-37))

```yaml
kubernetes:
  ingress:
    controlPlane:
      hostname: "mbcp.am.wso2.com"
```

The ingress is configured with:
- **TLS/SSL termination**: HTTPS enabled
- **Backend protocol**: HTTPS to pods
- **Session affinity**: Cookie-based sticky sessions
- **External IP**: `4.150.126.28`

## Access Instructions

### 1. Configure DNS

Add the following entry to your local hosts file:

**Linux/Mac**: `/etc/hosts`
```
4.150.126.28    mbcp.am.wso2.com
```

**Windows**: `C:\Windows\System32\drivers\etc\hosts`
```
4.150.126.28    mbcp.am.wso2.com
```

### 2. Access Portals

Once DNS is configured, access the following URLs:

| Portal | URL | Description |
|--------|-----|-------------|
| **Management Console** | https://mbcp.am.wso2.com/carbon/ | Admin console for system configuration |
| **API Publisher** | https://mbcp.am.wso2.com/publisher | Create and manage APIs |
| **Developer Portal** | https://mbcp.am.wso2.com/devportal | Browse and subscribe to APIs |

### 3. Login Credentials

```
Username: admin
Password: admin
```

> **Security Warning**: Change default credentials immediately in production environments.

### Alternative Access (Port Forwarding)

For testing without DNS configuration:

```bash
# Forward service port to localhost
kubectl port-forward svc/acp-wso2am-acp-service 9443:9443 -n apim-cp

# Access via
https://localhost:9443/carbon/
https://localhost:9443/publisher
https://localhost:9443/devportal
```

> **Note**: You will see certificate warnings in the browser - this is expected for self-signed certificates.

## Troubleshooting

### Common Issues

#### 1. Pods Not Starting - SSL Connection Error

**Symptom:**
```
ERROR: Connections using insecure transport are prohibited while --require_secure_transport=ON
```

**Cause**: Azure MySQL requires SSL connections, but JDBC URL has `useSSL=false` or missing SSL parameters.

**Solution**: Update JDBC URL to include:
```
?useSSL=false&requireSSL=true&verifyServerCertificate=false&allowPublicKeyRetrieval=true
```

#### 2. Communications Link Failure

**Symptom:**
```
ERROR: Communications link failure. The last packet sent successfully to the server was 0 milliseconds ago.
```

**Possible Causes:**
- Network connectivity issues between AKS and Azure MySQL
- Firewall rules blocking connection
- SSL certificate verification failure
- Database server not running

**Solutions:**

1. **Check Network Connectivity**:
```bash
# Test from a pod
kubectl run -it --rm debug --image=mysql:8.0 --restart=Never -- \
  mysql -h mbcp-mysql-server.mysql.database.azure.com -u apimadmin -p
```

2. **Verify Firewall Rules**:
   - Ensure AKS cluster IPs are allowed in Azure MySQL firewall
   - Check Azure MySQL Network settings

3. **Check SSL Configuration**:
   - Set `verifyServerCertificate=false` for testing
   - For production, add Azure MySQL CA certificate to truststore

#### 3. Ingress Not Accessible

**Symptom**: Cannot access `https://mbcp.am.wso2.com`

**Solutions**:

1. **Check Ingress External IP**:
```bash
kubectl get ingress -n apim-cp
# Verify ADDRESS column shows IP
```

2. **Verify DNS/Hosts File**:
```bash
# Test DNS resolution
ping mbcp.am.wso2.com
# Should resolve to 4.150.126.28
```

3. **Check NGINX Ingress Controller**:
```bash
kubectl get pods -n ingress-nginx
# All pods should be Running
```

#### 4. Pod CrashLoopBackOff

**Check Logs**:
```bash
kubectl logs <POD_NAME> -n apim-cp --previous
kubectl describe pod <POD_NAME> -n apim-cp
```

**Common Causes**:
- Database connection failures
- Resource limits too low (OOMKilled)
- Configuration errors
- Missing environment variables

#### 5. 503 Service Unavailable

**Symptom**: Ingress returns 503 error

**Cause**: Pods not ready or service endpoints missing

**Check**:
```bash
# Verify pods are ready
kubectl get pods -n apim-cp

# Check service endpoints
kubectl get endpoints -n apim-cp

# View ingress details
kubectl describe ingress acp-wso2am-acp-ingress -n apim-cp
```

### Debug Commands

```bash
# Get all resources in namespace
kubectl get all -n apim-cp

# Describe pod for events
kubectl describe pod <POD_NAME> -n apim-cp

# Get pod logs
kubectl logs <POD_NAME> -n apim-cp --tail=100

# Follow logs in real-time
kubectl logs -f <POD_NAME> -n apim-cp

# Execute commands in pod
kubectl exec -it <POD_NAME> -n apim-cp -- /bin/bash

# Check database connectivity from pod
kubectl exec -it <POD_NAME> -n apim-cp -- \
  mysql -h mbcp-mysql-server.mysql.database.azure.com -u apimadmin -p

# View ConfigMaps
kubectl get configmap -n apim-cp
kubectl describe configmap <CONFIG_NAME> -n apim-cp

# Check resource usage
kubectl top pods -n apim-cp
kubectl top nodes
```

## Security Considerations

### Current Setup (Development/Testing)

The current configuration is suitable for **development and testing** environments:

| Security Layer | Status | Notes |
|----------------|--------|-------|
| External → Ingress | ✅ TLS Encrypted | HTTPS enabled |
| Ingress → Pods | ✅ HTTPS | Backend protocol: HTTPS |
| Pods → Database | ⚠️ SSL (no cert verify) | Encrypted but vulnerable to MITM |
| Credentials | ❌ Plaintext in YAML | Passwords in configuration file |

### Production Hardening Recommendations

#### 1. Enable Database Certificate Verification

**Current Issue**: `verifyServerCertificate=false` makes connection vulnerable to man-in-the-middle attacks.

**Solution**:

a) **Download Azure MySQL CA Certificate**:
```bash
wget https://dl.cacerts.digicert.com/DigiCertGlobalRootG2.crt.pem
```

b) **Import to WSO2 Truststore**:
```bash
keytool -import -alias azure-mysql-ca \
  -file DigiCertGlobalRootG2.crt.pem \
  -keystore client-truststore.jks \
  -storepass wso2carbon
```

c) **Update JDBC URL**:
```yaml
url: "jdbc:mysql://...?useSSL=true&requireSSL=true&verifyServerCertificate=true&..."
```

#### 2. Use Kubernetes Secrets for Credentials

**Current Issue**: Passwords stored in plaintext in `acp-min.yaml`.

**Solution**:

```bash
# Create secret for database credentials
kubectl create secret generic db-credentials \
  --from-literal=apim-username='apimadmin@mbcp-mysql-server' \
  --from-literal=apim-password='ApimAdminP@ss!' \
  --from-literal=shared-username='sharedadmin@mbcp-mysql-server' \
  --from-literal=shared-password='SharedAdminP@ss!' \
  -n apim-cp

# Reference in deployment
env:
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef:
      name: db-credentials
      key: apim-password
```

#### 3. Integrate with Azure Key Vault

For enterprise deployments, use **Azure Key Vault Provider for Secrets Store CSI Driver**:

```bash
# Install CSI driver
helm repo add csi-secrets-store-provider-azure \
  https://azure.github.io/secrets-store-csi-driver-provider-azure/charts

helm install csi-secrets-store-provider-azure/csi-secrets-store-provider-azure \
  --generate-name \
  --namespace kube-system
```

#### 4. Network Policies

Restrict pod-to-pod communication:

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: apim-network-policy
  namespace: apim-cp
spec:
  podSelector:
    matchLabels:
      app: acp
  policyTypes:
  - Ingress
  - Egress
  ingress:
  - from:
    - namespaceSelector:
        matchLabels:
          name: ingress-nginx
    ports:
    - protocol: TCP
      port: 9443
  egress:
  - to:
    - namespaceSelector: {}
    ports:
    - protocol: TCP
      port: 3306  # MySQL
    - protocol: TCP
      port: 53    # DNS
```

#### 5. Change Default Credentials

```bash
# Access admin console
https://mbcp.am.wso2.com/carbon/

# Navigate to: Configure > User Management > Users
# Change admin password immediately
```

#### 6. Enable Pod Security Standards

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: apim-cp
  labels:
    pod-security.kubernetes.io/enforce: restricted
    pod-security.kubernetes.io/audit: restricted
    pod-security.kubernetes.io/warn: restricted
```

#### 7. Resource Limits and Quotas

```yaml
# Set resource limits for pods
resources:
  requests:
    memory: "2Gi"
    cpu: "1000m"
  limits:
    memory: "4Gi"
    cpu: "2000m"

# Set namespace quotas
apiVersion: v1
kind: ResourceQuota
metadata:
  name: apim-quota
  namespace: apim-cp
spec:
  hard:
    requests.cpu: "10"
    requests.memory: "20Gi"
    limits.cpu: "20"
    limits.memory: "40Gi"
```

#### 8. Regular Security Scans

```bash
# Scan container images
trivy image minurakariyawasam/wso2am-acp-custom:latest

# Scan Kubernetes manifests
kubesec scan deployment.yaml

# Check for vulnerabilities
kubectl get vulnerabilityreports -n apim-cp
```

## Maintenance

### Scaling

#### Horizontal Scaling (Add More Pods)

```bash
# Scale deployment
kubectl scale deployment acp-wso2am-acp-deployment-1 --replicas=3 -n apim-cp

# Verify
kubectl get pods -n apim-cp
```

#### Vertical Scaling (Increase Resources)

Update resource requests/limits in deployment:

```yaml
resources:
  requests:
    memory: "4Gi"
    cpu: "2000m"
  limits:
    memory: "8Gi"
    cpu: "4000m"
```

### Updates and Rollouts

#### Update to New Version

```bash
# Update Helm release
helm upgrade acp <WSO2_HELM_CHART> \
  -f acp-min.yaml \
  -n apim-cp

# Monitor rollout
kubectl rollout status deployment/acp-wso2am-acp-deployment-1 -n apim-cp

# View rollout history
kubectl rollout history deployment/acp-wso2am-acp-deployment-1 -n apim-cp
```

#### Rollback Deployment

```bash
# Rollback to previous version
kubectl rollout undo deployment/acp-wso2am-acp-deployment-1 -n apim-cp

# Rollback to specific revision
kubectl rollout undo deployment/acp-wso2am-acp-deployment-1 --to-revision=2 -n apim-cp
```

### Backup and Recovery

#### Database Backup

```bash
# Backup Azure MySQL databases
az mysql flexible-server db backup \
  --resource-group <RG_NAME> \
  --server-name mbcp-mysql-server \
  --database-name apim_db

az mysql flexible-server db backup \
  --resource-group <RG_NAME> \
  --server-name mbcp-mysql-server \
  --database-name shared_db
```

#### Kubernetes Configuration Backup

```bash
# Export all resources in namespace
kubectl get all -n apim-cp -o yaml > apim-cp-backup.yaml

# Backup ConfigMaps
kubectl get configmap -n apim-cp -o yaml > configmaps-backup.yaml

# Backup Secrets
kubectl get secret -n apim-cp -o yaml > secrets-backup.yaml
```

### Monitoring

#### Check Pod Health

```bash
# Get pod status
kubectl get pods -n apim-cp

# Check resource usage
kubectl top pods -n apim-cp

# View pod events
kubectl get events -n apim-cp --sort-by='.lastTimestamp'
```

#### Application Logs

```bash
# Stream logs
kubectl logs -f <POD_NAME> -n apim-cp

# Search logs for errors
kubectl logs <POD_NAME> -n apim-cp | grep ERROR

# Export logs
kubectl logs <POD_NAME> -n apim-cp > apim-logs.txt
```

#### Database Connection Monitoring

```bash
# Check active connections
kubectl exec -it <POD_NAME> -n apim-cp -- \
  mysql -h mbcp-mysql-server.mysql.database.azure.com -u apimadmin -p \
  -e "SHOW PROCESSLIST;"
```

### Health Checks

The deployment includes health probes:

```yaml
livenessProbe:
  httpGet:
    path: /services/Version
    port: 9443
    scheme: HTTPS
  initialDelaySeconds: 240
  periodSeconds: 10

readinessProbe:
  httpGet:
    path: /services/Version
    port: 9443
    scheme: HTTPS
  initialDelaySeconds: 240
  periodSeconds: 10
```

## Support and Documentation

### WSO2 Documentation

- [WSO2 API Manager Documentation](https://apim.docs.wso2.com/)
- [WSO2 API Manager Kubernetes Resources](https://github.com/wso2/kubernetes-apim)
- [WSO2 Helm Charts](https://hub.helm.sh/charts/wso2)

### Azure Documentation

- [Azure Kubernetes Service (AKS)](https://docs.microsoft.com/en-us/azure/aks/)
- [Azure Database for MySQL](https://docs.microsoft.com/en-us/azure/mysql/)
- [NGINX Ingress Controller on AKS](https://docs.microsoft.com/en-us/azure/aks/ingress-basic)

### Kubernetes Resources

- [Kubernetes Documentation](https://kubernetes.io/docs/)
- [kubectl Cheat Sheet](https://kubernetes.io/docs/reference/kubectl/cheatsheet/)
- [Helm Documentation](https://helm.sh/docs/)

## Contributing

For issues or improvements, please:

1. Document the issue with logs and configuration
2. Test in a non-production environment
3. Update this README if making architectural changes

## License

This deployment configuration follows WSO2's licensing terms. Refer to [WSO2 License](https://wso2.com/licenses/) for details.

---

**Last Updated**: 2025-11-07
**Maintainer**: SA Team
**Project**: MBCP POC
