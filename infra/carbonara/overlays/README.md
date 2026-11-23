# infra/carbonara/overlays — thin image-overlay recipes

For a change that only touches compiled output (the TypeScript `dist/`, the Carbonara
wrapper `.py` scripts, or the UI static bundle), a full 3-step worker rebuild (~23 GB) is
wasteful. The pattern used throughout this project is a **thin overlay**: a tiny image
`FROM` the last full image tag that `COPY`s in only the changed artefacts.

The three Dockerfiles here are the **exact recipes that produced the currently-deployed
`updated-carbonara-20261027` images** (the feature-F opt-in toggle release) — kept as a
reproducibility record and a template for future overlays.

| File | Base | Overlays |
|---|---|---|
| `Dockerfile.worker` | `bilbomd-worker:updated-carbonara-20260929` | rebuilt worker `dist/` + the runner wrapper + rebuilt `mongodb-schema` dist |
| `Dockerfile.backend` | `bilbomd-backend:updated-carbonara-20260921` | rebuilt backend `dist/` + rebuilt `mongodb-schema` dist |
| `Dockerfile.ui` | `bilbomd-ui:updated-carbonara-20260921` | rebuilt UI static bundle into nginx html |

## Build context convention

Each overlay expects the relevant build artefacts staged in the build context before
`podman build`:

```bash
# worker overlay example
mkdir -p ctx && cd ctx
cp -r <repo>/apps/worker/dist                      worker-dist
cp -r <repo>/packages/mongodb-schema/dist          mdbs-dist
cp    <repo>/infra/carbonara/carbonara_bilbomd_runner_refined.py .
podman build -f <repo>/infra/carbonara/overlays/Dockerfile.worker \
  -t <registry>/bilbomd-worker:<NEW_TAG> .
```

(Adjust the `FROM` base tag to the current deployed tag, and the staged dirs to what you
changed.) Then push + `helm upgrade --set *.image.tag=<NEW_TAG>` — see
`docs/handover/KUBERNETES_DEPLOYMENT.md`.

For a change that touches the **Carbonara engine** (C++/Python fork) rather than just the
wrappers/dist, a thin overlay is **not** enough — do a full step-3 rebuild with
`infra/carbonara/build-worker-images.sh`.
