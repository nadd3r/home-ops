#!/usr/bin/env bash
#
# Validates everything Flux applies to one cluster with kubeconform:
#   1. the Flux entrypoint in kubernetes/clusters/<cluster>/
#   2. each folder in kubernetes/{infrastructure,apps}/<cluster>/ (namespaces
#      and the Flux Kustomizations that deploy each app)
#   3. every path those Flux Kustomizations point at (the apps themselves)
#
# Usage: kubeconform.sh <cluster>

set -euo pipefail

if [[ $# -ne 1 || -z "$1" ]]; then
    echo "Usage: $0 <cluster>" >&2
    exit 2
fi

CLUSTER="$1"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KUBERNETES_DIR="${ROOT_DIR}/kubernetes"

if [[ ! -d "${KUBERNETES_DIR}/clusters/${CLUSTER}" ]]; then
    echo "Unknown cluster '${CLUSTER}': ${KUBERNETES_DIR}/clusters/${CLUSTER} does not exist" >&2
    exit 2
fi

kustomize_args=("--load-restrictor=LoadRestrictionsNone")
kubeconform_args=(
    "-strict"
    "-ignore-missing-schemas"
    "-schema-location"
    "default"
    "-schema-location"
    "https://k8s-schemas.home-operations.com/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json"
    "-summary"
)

failures=()

# Builds a kustomization and validates the output.
validate_kustomization() {
    local dir="$1"
    echo "=== ${dir#"${ROOT_DIR}/"}"
    if ! kustomize build "${dir}" "${kustomize_args[@]}" | kubeconform "${kubeconform_args[@]}"; then
        failures+=("${dir#"${ROOT_DIR}/"}")
    fi
}

echo "=== Validating the Flux entrypoint for ${CLUSTER}"
echo "=== kubernetes/clusters/${CLUSTER}"
if ! kubeconform "${kubeconform_args[@]}" "${KUBERNETES_DIR}/clusters/${CLUSTER}"; then
    failures+=("kubernetes/clusters/${CLUSTER}")
fi

echo "=== Validating ${CLUSTER} overlays"
overlays=()
for layer in infrastructure apps; do
    for dir in "${KUBERNETES_DIR}/${layer}/${CLUSTER}"/*/; do
        [[ -f "${dir}/kustomization.yaml" ]] || continue
        overlays+=("${dir%/}")
        validate_kustomization "${dir%/}"
    done
done

echo "=== Validating the paths the ${CLUSTER} Flux Kustomizations point at"
mapfile -t paths < <(
    for dir in "${overlays[@]}"; do
        kustomize build "${dir}" "${kustomize_args[@]}" 2>/dev/null \
            | yq --no-doc 'select(.apiVersion == "kustomize.toolkit.fluxcd.io/*" and .kind == "Kustomization") | .spec.path'
    done | sort -u
)
for path in "${paths[@]}"; do
    if [[ "${path}" == *"<cluster>"* ]]; then
        echo "=== ${path}: placeholder was not replaced by the ${CLUSTER} overlay"
        failures+=("${path}")
    elif [[ ! -f "${ROOT_DIR}/${path#./}/kustomization.yaml" ]]; then
        echo "=== ${path}: no kustomization.yaml at this path"
        failures+=("${path}")
    else
        validate_kustomization "${ROOT_DIR}/${path#./}"
    fi
done

if (( ${#failures[@]} > 0 )); then
    echo "=== ${#failures[@]} failure(s) for ${CLUSTER}:"
    printf '  - %s\n' "${failures[@]}"
    exit 1
fi
echo "=== All manifests for ${CLUSTER} are valid"
