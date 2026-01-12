# About
A local registry for docker images running on kubernetes cluster.

# Install
1. Run `install_registry.py`.
2. Install TLS certificates on K3s nodes (see below)

This will result in the creation of these files which will be applied by the script using `kubectl apply -f` commands.

# Project Structure
```
registry/
├── .gitignore
├── README.md
├── install_registry.sh
├── auth/
│   └── htpasswd
├── certs/
│   ├── tls.crt
│   └── tls.key
└── manifests/
    ├── registry-config.yaml
    ├── registry-deployment.yaml
    ├── registry-pv.yaml
    ├── registry-pvc.yaml
    └── registry-svc.yaml
```

# Post install (manual)
## Trust certificates
### Install certificates on K3s nodes (Linux)
Copy the `/certs/tls.crt` to all nodes in the K3s cluster to make the registry accessible.

1. Ensure Docker on all k3s nodes trust the registry by copingin the TLS cert:
```bash
    sudo mkdir -p /etc/docker/certs.d/192.168.1.1:5000
    sudo cp certs/tls.crt /etc/docker/certs.d/192.168.1.1:5000
```
2. Add to registry's ClusterIP to DNS server or local /etc/hosts file: <ClusterIP><space><localhost>
```bash
    sudo nano /etc/hosts
```
3. (Optional) add 
```bash
    sudo nano ~/.docker/config.json
        # {
        #   "insecure-registries": ["192.168.1.1:5000","your-other-insecure-registry:port"]
        # }
```

### Install certificates in Windows
1. Double-click the certificate file at certs\tls.crt
2. Click "Install Certificate"
3. Select "Local Machine" (requires admin)
4. Choose "Place all certificates in the following store"
5. Select "Trusted Root Certification Authorities"
6. Complete the wizard
7. Restart Docker Desktop
