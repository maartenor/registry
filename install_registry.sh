#!/bin/bash
# Adapted from (and with thanks to) : https://medium.com/@abiolaadedayo1993/setting-up-a-private-docker-registry-in-kubernetes-ed1d46b82dd4

# Registry credentials:
USERNAME="username"
PASSWORD="password"

CERT_DIR="certs"
CERT_DOMAIN_NAME="localhost"
AUTH_DIR="auth"

REGISTRY_NAME="docker-registry"
REGISTRY_NAMESPACE="develop"
REGISTRY_IMAGE="registry:2.8.2"
REGISTRY_PORT=5000
REGISTRY_PV_SIZE="20Gi"
REGISTRY_PVC_SIZE="20Gi"
REGISTRY_SVC_EXT_IP="192.168.1.1"

FILE=$CERT_DIR/tls.crt
if [ -f "$FILE" ]; then
    echo "$FILE exists."
else
	echo ""
  echo "Creating TLS certificat and key... "

	mkdir -p $CERT_DIR

	openssl req -x509 -newkey rsa:4096 -days 365 -nodes -sha256 \
		-keyout $CERT_DIR/tls.key -out $CERT_DIR/tls.crt \
		-subj "/CN=$CERT_DOMAIN_NAME" \
		-addext "subjectAltName=DNS:$CERT_DOMAIN_NAME,IP:$REGISTRY_SVC_EXT_IP"
fi

FILE=$AUTH_DIR/htpasswd
if [ -f "$FILE" ]; then
    echo "$FILE exists."
else 
  echo ""
  echo "Generating user and passwords..."

  mkdir -p $AUTH_DIR

  docker run --rm --entrypoint htpasswd \
    -v $(pwd)/$AUTH_DIR:/auth \
    httpd:2 -Bbn $USERNAME $PASSWORD > $AUTH_DIR/htpasswd
fi

echo ""
echo "Generating secrets..."

if kubectl get secrets -n $REGISTRY_NAMESPACE| grep -q docker-certs-secret 
then
	echo "  Secret docker-cert-secret already exists. No new secret will be created..."
else
	kubectl -n $REGISTRY_NAMESPACE create secret tls docker-certs-secret \
	  --cert=./$CERT_DIR/tls.crt --key=./$CERT_DIR/tls.key
fi

if kubectl get secrets -n $REGISTRY_NAMESPACE | grep -q docker-auth-secret
then
	echo "  Secret docker-auth-secret already exists. No new secret will be created..."
else
	kubectl -n $REGISTRY_NAMESPACE create secret generic docker-auth-secret \
	  --from-file=./$AUTH_DIR/htpasswd
fi

if kubectl get secrets -n $REGISTRY_NAMESPACE | grep -q $REGISTRY_NAME
then
	echo "  Secret $REGISTRY_NAME already exists. No new secret will be created..."
else
	echo "Creating secret $REGISTRY_NAME on K3s to allow pulling images from registry..."
	kubectl -n $REGISTRY_NAMESPACE create secret docker-registry $REGISTRY_NAME \
	  --docker-server=$REGISTRY_DOMAIN_NAME:$REGISTRY_PORT \
	  --docker-username=$USERNAME \
	  --docker-password=$PASSWORD
fi

echo ""
echo "Creating manifest yaml files..."

mkdir -p manifests

cat <<EOF > manifests/registry-pv.yaml
apiVersion: v1
kind: PersistentVolume
metadata:
  name: registry-pv
  namespace: $REGISTRY_NAMESPACE
spec:
  capacity:
    storage: $REGISTRY_PV_SIZE
  storageClassName: local-storage
  accessModes:
  - ReadWriteOnce
  hostPath:
    path: /data/registry
    type: DirectoryOrCreate
  persistentVolumeReclaimPolicy: Retain
EOF
  #storageClassName: nfs-client # also update pvc to same class
  #   nfs:
  #   path: /mnt/extdsk/cluster_data/registry
  #   server: 192.168.179.62  # rpiCM4-2
  # mountOptions:
  # - noatime
  # - nfsvers=3

cat <<EOF > manifests/registry-pvc.yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: registry-pvc
  namespace: $REGISTRY_NAMESPACE
spec:
  storageClassName: local-storage
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: $REGISTRY_PVC_SIZE
EOF

cat <<EOF > manifests/registry-config.yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: registry-config
  namespace: $REGISTRY_NAMESPACE
data:
  config.yml: |
    version: 0.1
    log:
      fields:
        service: registry
    storage:
      delete:
        enabled: false
      filesystem:
        rootdirectory: /var/lib/registry
      maintenance:
        uploadpurging:
          enabled: true
          age: 168h
          interval: 24h
          dryrun: false
    http:
      addr: :5000
      headers:
        X-Content-Type-Options: [nosniff]
      timeout:
        read: 300s
        write: 300s
        idle: 300s
      net: tcp
    health:
      storagedriver:
        enabled: true
        interval: 10s
        threshold: 3
EOF

cat <<EOF > manifests/registry-deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: registry
  namespace: $REGISTRY_NAMESPACE
  labels:
    app: registry
spec:
  replicas: 1
  selector:
    matchLabels:
      app: registry
  template:
    metadata:
      labels:
        app: registry
    spec:
      containers:
      - name: registry
        image: $REGISTRY_IMAGE
        ports:
        - containerPort: 5000
        volumeMounts:
        - name: registry-storage
          mountPath: /var/lib/registry
        - name: registry-config
          mountPath: /etc/docker/registry
          readOnly: true
        - name: certs
          mountPath: /certs
          readOnly: true
        - name: auth
          mountPath: /auth
          readOnly: true
        env:
        - name: REGISTRY_HTTP_TLS_CERTIFICATE
          value: /certs/tls.crt
        - name: REGISTRY_HTTP_TLS_KEY
          value: /certs/tls.key
        - name: REGISTRY_AUTH
          value: htpasswd
        - name: REGISTRY_AUTH_HTPASSWD_REALM
          value: "Registry Realm"
        - name: REGISTRY_AUTH_HTPASSWD_PATH
          value: /auth/htpasswd
        - name: REGISTRY_HTTP_SECRET
          value: "$(openssl rand -hex 32)"
        - name: REGISTRY_CONFIGURATION_PATH
          value: /etc/docker/registry/config.yml
      volumes:
      - name: registry-storage
        persistentVolumeClaim:
          claimName: registry-pvc
      - name: registry-config
        configMap:
          name: registry-config
      - name: certs
        secret:
          secretName: docker-certs-secret
      - name: auth
        secret:
          secretName: docker-auth-secret
EOF

cat <<EOF > manifests/registry-svc.yaml
apiVersion: v1
kind: Service
metadata:
  name: registry
  namespace: $REGISTRY_NAMESPACE
spec:
  selector:
    app: registry
  ports:
  - port: $REGISTRY_PORT
    targetPort: 5000
  type: LoadBalancer
  loadBalancerIP: $REGISTRY_SVC_EXT_IP
EOF

echo ""
echo "Deploying manifest yaml files..."

kubectl apply -f manifests/registry-pv.yaml
kubectl apply -f manifests/registry-pvc.yaml
kubectl apply -f manifests/registry-config.yaml
kubectl apply -f manifests/registry-deployment.yaml
kubectl apply -f manifests/registry-svc.yaml

echo ""
echo "Copying certificates to this machine's trusted TLS store..."
# sudo needed for these actions
if [ "$EUID" -ne 0 ]
  then echo ""
  echo "!! Please run these commands as root"
  echo ""
  sleep 3  # TODO change to longer sleep
fi

echo "     sudo cp certs/tls.crt /usr/local/share/ca-certificates/tls.crt"
echo "     sudo update-ca-certificates --fresh" 
echo ""
echo "!! Apply to *all* nodes in cluster:"
echo "  1. Copy the /certs/tls.crt to (your) workstation(s) :"
echo ""
echo "     sudo cp certs/tls.crt /usr/local/share/ca-certificates/tls.crt"
echo "     sudo update-ca-certificates --fresh"
echo ""
# # For dev instance, also add TLS cert as insecure registry 
# sudo nano /etc/docker/daemon.json

# {
#   "insecure-registries": ["your-insecure-registry:port"]
# }
echo "  2. Ensure Docker on all k3s nodes trust the registry by copingin the TLS cert:"
echo ""
echo "     sudo mkdir -p /etc/docker/certs.d/$CERT_DOMAIN_NAME:$REGISTRY_PORT"
echo "     sudo cp certs/tls.crt /etc/docker/certs.d/$CERT_DOMAIN_NAME:$REGISTRY_PORT"
echo ""
echo "  3. Add to /etc/hosts files the clusterIP : <ClusterIP><space><$CERT_DOMAIN_NAME>"
echo ""
echo "     sudo nano /etc/hosts"
echo ""
echo "!! You can login and push and pull images!"
echo ""
echo "     docker login $CERT_DOMAIN_NAME:$REGISTRY_PORT -u $USERNAME -p $PASSWORD"
echo " To push an image:"
echo ""
echo "     docker tag <image_name> $CERT_DOMAIN_NAME:$REGISTRY_PORT/<image_name>"
echo "     docker push $CERT_DOMAIN_NAME:$REGISTRY_PORT/<image_name>"
echo ""
echo "  To pull: "
echo "     docker pull $CERT_DOMAIN_NAME:$REGISTRY_PORT/<image_name>"
