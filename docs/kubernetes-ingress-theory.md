# Kubernetes Ingress Theory: How Pods Connect to Ingress Controllers

## The Core Concept: It's NOT Automatic - It's Configuration-Based!

The pods/services don't "automatically choose" the ingress controller. Instead, **you explicitly tell the ingress controller to route traffic to your services** through configuration.

---

## The Three Key Components

```
┌─────────────────────────────────────────────────────────────────┐
│                                                                 │
│  1. INGRESS CONTROLLER (The Worker)                            │
│     - Actual software (NGINX pods)                             │
│     - Watches for Ingress resources                            │
│     - Configures routing rules                                 │
│                                                                 │
│  2. INGRESS RESOURCE (The Instructions)                        │
│     - Configuration file (YAML)                                │
│     - Defines routing rules                                    │
│     - Links hostnames to services                              │
│                                                                 │
│  3. SERVICE + PODS (The Backends)                              │
│     - Your application (WSO2 APIM)                             │
│     - Receives traffic from ingress controller                 │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

---

## How It Actually Works: Step-by-Step

### Step 1: Deploy Your Application (WSO2 APIM)

First, you deploy your WSO2 pods and create a Service:

```yaml
# This creates your WSO2 pods
apiVersion: apps/v1
kind: Deployment
metadata:
  name: acp-wso2am-acp-deployment-1
  namespace: apim-cp
spec:
  replicas: 1
  template:
    spec:
      containers:
      - name: wso2am
        image: wso2/wso2am:4.3.0
        ports:
        - containerPort: 9443
```

```yaml
# This creates a Service to expose the pods
apiVersion: v1
kind: Service
metadata:
  name: acp-wso2am-acp-service
  namespace: apim-cp
spec:
  type: ClusterIP  # Internal only!
  selector:
    app: acp-wso2am  # Matches pods with this label
  ports:
  - port: 9443
    targetPort: 9443
```

**At this point:**
- ❌ Pods are NOT accessible from outside the cluster
- ✅ Service has internal IP (like 10.0.121.235)
- ✅ Only accessible within the cluster

---

### Step 2: Create an Ingress Resource (The Instructions)

You create an Ingress resource that tells NGINX what to do:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: acp-wso2am-acp-ingress
  namespace: apim-cp
  annotations:
    nginx.ingress.kubernetes.io/backend-protocol: HTTPS
spec:
  ingressClassName: nginx  # ← CRITICAL: This tells which controller to use
  rules:
  - host: mbcp.am.wso2.com  # ← Match this hostname
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: acp-wso2am-acp-service  # ← Forward to this service
            port:
              number: 9443
```

**This configuration says:**
1. "Hey NGINX Ingress Controller (ingressClassName: nginx)"
2. "When you receive requests for mbcp.am.wso2.com"
3. "Forward them to acp-wso2am-acp-service on port 9443"

---

### Step 3: NGINX Ingress Controller Reads the Configuration

The NGINX Ingress Controller is constantly watching Kubernetes for Ingress resources:

```bash
# NGINX controller runs this loop continuously:
while true; do
  # 1. Watch for Ingress resources
  kubectl get ingress --all-namespaces -w

  # 2. Read their configuration
  # 3. Generate NGINX config files
  # 4. Reload NGINX with new config
done
```

**What NGINX does internally:**

1. **Discovers the Ingress resource:**
   ```bash
   # NGINX sees this
   Ingress: acp-wso2am-acp-ingress
   Namespace: apim-cp
   IngressClass: nginx  ← "This is for me!"
   Host: mbcp.am.wso2.com
   Backend: acp-wso2am-acp-service:9443
   ```

2. **Looks up the Service endpoints:**
   ```bash
   # NGINX queries Kubernetes API
   kubectl get endpoints acp-wso2am-acp-service -n apim-cp

   # Returns actual pod IPs:
   NAME                       ENDPOINTS
   acp-wso2am-acp-service     10.244.4.214:9443,10.244.4.142:9443
   ```

3. **Generates NGINX configuration:**
   ```nginx
   # NGINX generates this config internally:
   upstream apim-cp-acp-wso2am-acp-service-9443 {
       server 10.244.4.214:9443;  # Pod 1 IP
       server 10.244.4.142:9443;  # Pod 2 IP
   }

   server {
       listen 443 ssl;
       server_name mbcp.am.wso2.com;

       location / {
           proxy_pass https://apim-cp-acp-wso2am-acp-service-9443;
           proxy_set_header Host $host;
           proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
       }
   }
   ```

4. **Reloads NGINX with new config**

---

## The Complete Traffic Flow

Let's trace a real request from your browser to the WSO2 pod:

```
┌─────────────────────────────────────────────────────────────────────┐
│ Step 1: User Types URL                                              │
└─────────────────────────────────────────────────────────────────────┘
   Your Browser: https://mbcp.am.wso2.com/publisher
                          ↓
┌─────────────────────────────────────────────────────────────────────┐
│ Step 2: DNS Resolution                                              │
└─────────────────────────────────────────────────────────────────────┘
   /etc/hosts: mbcp.am.wso2.com → 4.150.126.28
                          ↓
┌─────────────────────────────────────────────────────────────────────┐
│ Step 3: Request Hits Azure Load Balancer                           │
└─────────────────────────────────────────────────────────────────────┘
   Azure LoadBalancer: 4.150.126.28:443
                          ↓
┌─────────────────────────────────────────────────────────────────────┐
│ Step 4: LoadBalancer Forwards to NGINX Ingress Controller Pod      │
└─────────────────────────────────────────────────────────────────────┘
   LoadBalancer Service (ingress-nginx-controller)
   Forwards to: ingress-nginx-controller-668c4fc947-wmng7
   Pod IP: 10.244.x.x:443
                          ↓
┌─────────────────────────────────────────────────────────────────────┐
│ Step 5: NGINX Checks Host Header                                   │
└─────────────────────────────────────────────────────────────────────┘
   NGINX reads HTTP header:
   Host: mbcp.am.wso2.com

   Matches Ingress rule:
   - host: mbcp.am.wso2.com
     backend: acp-wso2am-acp-service:9443
                          ↓
┌─────────────────────────────────────────────────────────────────────┐
│ Step 6: NGINX Forwards to Service (via Pod IP)                     │
└─────────────────────────────────────────────────────────────────────┘
   NGINX bypasses the Service abstraction!
   Directly connects to pod IP: 10.244.4.214:9443
   (NGINX maintains this list by watching Endpoints)
                          ↓
┌─────────────────────────────────────────────────────────────────────┐
│ Step 7: WSO2 Pod Receives Request                                  │
└─────────────────────────────────────────────────────────────────────┘
   Pod: acp-wso2am-acp-deployment-1-xxxxx
   Container: wso2am
   Port: 9443
   Processes request and returns response
                          ↓
┌─────────────────────────────────────────────────────────────────────┐
│ Step 8: Response Travels Back Through NGINX to User                │
└─────────────────────────────────────────────────────────────────────┘
```

---

## Key Point: The "ingressClassName" Field

This is THE critical configuration that connects everything:

```yaml
spec:
  ingressClassName: nginx  # ← This is how WSO2 "chooses" NGINX
```

### How It Works:

1. **IngressClass Resource Exists:**
   ```bash
   kubectl get ingressclass nginx -o yaml
   ```

   Output:
   ```yaml
   apiVersion: networking.k8s.io/v1
   kind: IngressClass
   metadata:
     name: nginx
   spec:
     controller: k8s.io/ingress-nginx  # ← This identifies the controller
   ```

2. **NGINX Controller Watches for This Class:**

   The NGINX controller is configured to watch for Ingresses with `ingressClassName: nginx`:

   ```bash
   kubectl get deployment ingress-nginx-controller -n ingress-nginx -o yaml | grep ingress-class
   ```

   You'll see:
   ```yaml
   - --ingress-class=nginx
   - --controller-class=k8s.io/ingress-nginx
   ```

3. **Match Made:**
   - Your Ingress says: `ingressClassName: nginx`
   - NGINX controller watches for: `--ingress-class=nginx`
   - They match! → NGINX processes your Ingress

---

## Multiple Ingress Controllers: How Routing Works

You can have multiple ingress controllers in the same cluster!

```
Kubernetes Cluster
│
├─ NGINX Ingress Controller
│  └─ Watches for: ingressClassName: nginx
│
├─ Traefik Ingress Controller
│  └─ Watches for: ingressClassName: traefik
│
└─ Azure Application Gateway Ingress Controller
   └─ Watches for: ingressClassName: azure/application-gateway
```

**Example with Multiple Controllers:**

```yaml
# This goes to NGINX
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: nginx-ingress
spec:
  ingressClassName: nginx  # ← NGINX handles this
  rules:
  - host: api.example.com
    http:
      paths:
      - path: /
        backend:
          service:
            name: api-service
            port:
              number: 8080
---
# This goes to Traefik
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: traefik-ingress
spec:
  ingressClassName: traefik  # ← Traefik handles this
  rules:
  - host: app.example.com
    http:
      paths:
      - path: /
        backend:
          service:
            name: app-service
            port:
              number: 3000
```

Each controller **only processes** Ingresses with its matching class!

---

## How NGINX Discovers Pod IPs: The Endpoints Watch

This is the magic of how NGINX knows which pods to send traffic to:

### 1. Service Selector Matches Pods

```yaml
# Service definition
apiVersion: v1
kind: Service
metadata:
  name: acp-wso2am-acp-service
spec:
  selector:
    app: acp-wso2am  # ← Matches pods with this label
  ports:
  - port: 9443
```

### 2. Kubernetes Creates Endpoints Object

When pods match the selector, Kubernetes automatically creates an Endpoints object:

```bash
kubectl get endpoints acp-wso2am-acp-service -n apim-cp -o yaml
```

```yaml
apiVersion: v1
kind: Endpoints
metadata:
  name: acp-wso2am-acp-service
subsets:
- addresses:
  - ip: 10.244.4.214  # Pod 1 IP
    targetRef:
      name: acp-wso2am-acp-deployment-1-7d5f8b9c6d-abc12
  - ip: 10.244.4.142  # Pod 2 IP
    targetRef:
      name: acp-wso2am-acp-deployment-2-6c8d7a5b4c-def34
  ports:
  - port: 9443
```

### 3. NGINX Watches Endpoints

NGINX Ingress Controller watches the Endpoints object:

```bash
# Conceptually, NGINX does this:
kubectl get endpoints -A -w  # Watch mode
```

When endpoints change (pod added/removed), NGINX:
1. Detects the change
2. Updates its internal upstream configuration
3. Reloads NGINX (gracefully, no downtime)

---

## Practical Verification

Let's verify this theory with your actual setup:

### 1. Check Your Ingress Configuration

```bash
kubectl get ingress acp-wso2am-acp-ingress -n apim-cp -o yaml
```

Look for:
- `ingressClassName: nginx` ← Links to NGINX controller
- `backend.service.name: acp-wso2am-acp-service` ← Target service
- `host: mbcp.am.wso2.com` ← Hostname routing

### 2. Check What NGINX Controller Sees

```bash
# View NGINX's generated configuration
kubectl exec -n ingress-nginx ingress-nginx-controller-668c4fc947-wmng7 -- cat /etc/nginx/nginx.conf | grep -A 20 "mbcp.am.wso2.com"
```

You should see:
```nginx
server {
    server_name mbcp.am.wso2.com;
    # ... upstream configuration pointing to your pod IPs
}
```

### 3. Check Service → Pod Mapping

```bash
# See which pods the service points to
kubectl get endpoints acp-wso2am-acp-service -n apim-cp

# Compare with actual pods
kubectl get pods -n apim-cp -o wide
```

The pod IPs should match the endpoint IPs!

### 4. Test the Full Path

```bash
# Test external access (through NGINX)
curl -kI -H "Host: mbcp.am.wso2.com" https://4.150.126.28/publisher

# Test internal access (bypass NGINX)
kubectl run -it --rm debug --image=curlimages/curl --restart=Never -- \
  curl -k https://acp-wso2am-acp-service.apim-cp.svc.cluster.local:9443/publisher
```

---

## Common Misconceptions

### ❌ Misconception 1: "Pods automatically register with ingress"
**Reality:** You must create an Ingress resource that explicitly defines the routing.

### ❌ Misconception 2: "Service directly talks to ingress controller"
**Reality:** NGINX bypasses the Service and connects directly to pod IPs (via Endpoints).

### ❌ Misconception 3: "One ingress per service"
**Reality:** One Ingress can route to multiple services based on paths:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: multi-service-ingress
spec:
  ingressClassName: nginx
  rules:
  - host: example.com
    http:
      paths:
      - path: /api
        backend:
          service:
            name: api-service
            port:
              number: 8080
      - path: /web
        backend:
          service:
            name: web-service
            port:
              number: 3000
```

---

## The Watch Mechanism: How It All Updates

NGINX Ingress Controller uses Kubernetes **watches** to stay synchronized:

```go
// Conceptual code (simplified)
func main() {
    // Watch for Ingress resources
    watchIngresses()

    // Watch for Service changes
    watchServices()

    // Watch for Endpoint changes (pod IPs)
    watchEndpoints()

    // When anything changes:
    for change := range changes {
        reconfigureNGINX()
        reloadNGINX()
    }
}
```

### What Triggers NGINX Reconfiguration:

1. **New Ingress created** → NGINX adds routing rules
2. **Ingress deleted** → NGINX removes routing rules
3. **Ingress updated** → NGINX updates routing rules
4. **Pod added/removed** → NGINX updates upstream servers
5. **Service selector changed** → NGINX updates endpoint list

---

## Summary: The Answer to Your Question

**Q: How do WSO2 pods/services automatically choose the NGINX Ingress Controller?**

**A: They don't "choose" automatically. Here's what actually happens:**

1. **You deploy** WSO2 pods and create a Service
2. **You create** an Ingress resource with:
   - `ingressClassName: nginx` ← Explicitly tells which controller to use
   - `backend.service.name: acp-wso2am-acp-service` ← Explicitly defines the target
3. **NGINX watches** for Ingresses with `ingressClassName: nginx`
4. **NGINX finds** your pod IPs by watching the Service's Endpoints
5. **NGINX configures** itself to route `mbcp.am.wso2.com` → pod IPs
6. **Traffic flows** through this configured route

**The key:** It's all **explicit configuration**, not automatic discovery!

---

## Visual Summary

```
You Create:                    NGINX Watches:                Result:
┌─────────────┐               ┌──────────────┐              ┌────────────┐
│   Ingress   │──────────────>│    NGINX     │──────────────>│  Routing   │
│  Resource   │               │  Controller  │              │   Works!   │
└─────────────┘               └──────────────┘              └────────────┘
      │                              │                              │
      │ References                   │ Watches                      │
      ▼                              ▼                              ▼
┌─────────────┐               ┌──────────────┐              ┌────────────┐
│   Service   │──────────────>│  Endpoints   │──────────────>│  Pod IPs   │
└─────────────┘               └──────────────┘              └────────────┘
      │                                                            │
      │ Selects                                                    │
      └────────────────────────────────────────────────────────────┘
```

---

## Next Steps

1. **Experiment:** Try creating a new Ingress with a different hostname
2. **Watch:** Use `kubectl get events -n ingress-nginx -w` to see NGINX react to changes
3. **Inspect:** Look at NGINX's actual config: `kubectl exec -n ingress-nginx <pod> -- cat /etc/nginx/nginx.conf`
4. **Test:** Create an Ingress with wrong `ingressClassName` and see it ignored by NGINX

Understanding this theory helps you debug routing issues, plan multi-tenant setups, and optimize your ingress configuration!
