# Prepare Agent Substrate

Use an existing [Agent Substrate](https://github.com/agent-substrate/substrate) installation with working snapshot storage and Cloud Hypervisor microVM support. The lifecycle commands in this template target Substrate v0.6.0. Use the matching `kubectl-ate` CLI. A separate Kubernetes cluster for Coder is not required.

## 1. Prepare the workers

If you already have a microVM pool labeled `workload: coder-microvm`, reuse it. Otherwise replace `WORKER_IMAGE_MICROVM` in [the worker pool](./substrate-cluster.yaml) with your installation's microVM worker image digest and size the pool for one worker per running workspace. Apply the manifest to the Substrate cluster:

```sh
kubectl apply -f substrate-cluster.yaml
kubectl -n coder-workspaces get workerpool coder-microvm
```

## 2. Give the provisioner access

Use a dedicated [external Coder provisioner](https://coder.com/docs/admin/provisioners) with the Substrate cluster as its Kubernetes context. Route this template only to that provisioner. Do not run untrusted templates on it. The CLI needs to read the server trust bundle and reach the Substrate API. With its default port forwarding, it also needs to read the API Service, list pods and open a port forward in `ate-system`.

Use a separate atespace, not one shared with Substrate users. As a cluster administrator, change the ServiceAccount in [the access policy](./access-policy.yaml) to the provisioner's identity, then run:

```sh
kubectl ate create atespace coder-native
kubectl ate create access-policy -a coder-native -f access-policy.yaml
```

Mount a rotating token on the provisioner pod. Add the volume to the pod spec and mount it read-only at `/var/run/ate` on the provisioner container:

```yaml
volumes:
  - name: ate
    projected:
      sources:
        - serviceAccountToken:
            audience: api.ate-system.svc
            path: token
```

Verify access from the provisioner. Do not fall back to the shared bootstrap owner.

```sh
kubectl-ate --token-file=/var/run/ate/token get actors -a coder-native
```

## 3. Choose a workspace image

Use your existing image with `/usr/local/bin/coder`, a `coder` user and group with ID 1000, `/bin/sh`, `chown`, and `setpriv`. The worker must be able to pull the image. The VM mounts a durable volume over `/home/coder`, so install tools outside that path. No custom entry point is needed.

Set `image` on the Coder template to the full image reference including its SHA-256 digest. Keep the atespace and Kubernetes context stable for the lifetime of the workspaces.

## Existing deployments

Use a new Coder template for this layout. It does not adopt actors that another controller manages. Keep the old controller running until users have copied their files out of the old workspaces and deleted them.
