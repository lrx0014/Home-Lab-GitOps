# Home Lab GitOps Layout

This repository is organized for Argo CD GitOps with an app-of-apps entrypoint.

## Structure

- `gitops/bootstrap/root-application.yaml`: root Argo CD application.
- `gitops/apps/`: child `Application` resources.
- `gitops/manifests/<component>/`: plain Kubernetes manifests managed with Kustomize.
- `gitops/values/<component>/`: Helm values files.
- `gitops/config/homelab-config.example.yaml`: unified config template.
- `scripts/apply-config.rb`: render unified config into all manifests/values/apps.
- `secrets/examples/`: non-sensitive examples only.

## Unified Config Workflow

1. Copy template:

```bash
cp gitops/config/homelab-config.example.yaml gitops/config/homelab-config.yaml
```

2. Edit only `gitops/config/homelab-config.yaml`.
3. Render to all related files:

```bash
ruby scripts/apply-config.rb gitops/config/homelab-config.yaml
```

You only need to change fields you care about; all other keys use built-in defaults from the renderer.

This updates repo URL, domains, ingress hosts, contact email, and related Helm/logging credential placeholders in one pass.

## Secrets Policy

- Never commit real credentials.
- Real secret manifests must stay under `secrets/` and are ignored by Git.
- Replace `REPLACE_ME` placeholders locally before deployment.

## First Sync

1. Apply your local secrets from private files under `secrets/`.
2. Apply root app:

```bash
kubectl apply -f gitops/bootstrap/root-application.yaml
```
