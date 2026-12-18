set no-exit-message
set quiet
set shell := ['bash', '-euo', 'pipefail', '-c']
set script-interpreter := ['bash', '-euo', 'pipefail']
set default-list
set default-script

bootstrap_dir := source_directory()
kubernetes_dir := justfile_dir() + '/kubernetes'
talos_dir := justfile_dir() + '/talos'
sops_config := justfile_dir() + '/.sops.yaml'

# GitHub's published SSH host keys (https://api.github.com/meta), pinned in each
# deploy key Secret so Flux trusts github.com without scanning it first.
github_known_hosts := '''
    github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
    github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=
    github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=
'''

# Keys are only ever created, never replaced: each step is skipped when its
# file already exists. The deploy key Secret is encrypted straight from stdin,
# so the plaintext Secret never touches the disk.
[doc("Create the age key and a cluster's deploy key (existing keys are kept)")]
[group('bootstrap')]
init cluster: (require cluster)
    age_key="${SOPS_AGE_KEY_FILE:?SOPS_AGE_KEY_FILE is not set, is mise active?}"
    if [[ -f "$age_key" ]]; then
        just log info "age key exists, skipping" file "$age_key"
    else
        age-keygen -pq --output "$age_key" 2>/dev/null
        just log info "Created age key" file "$age_key"
    fi
    if ! grep -qF "$(age-keygen -y "$age_key")" "{{ sops_config }}"; then
        just log fatal "The age public key is not a recipient in .sops.yaml; add it before creating secrets" file "{{ sops_config }}"
    fi

    dir="{{ bootstrap_dir }}/{{ cluster }}"
    key="$dir/deploy.key"
    secret="$dir/deploy-key.sops.yaml"
    mkdir -p "$dir"
    if [[ -f "$secret" ]]; then
        just log info "Deploy key Secret exists, skipping" file "$secret"
        exit 0
    fi
    if [[ ! -f "$key" ]]; then
        ssh-keygen -t ed25519 -C "deploy-key-{{ cluster }}" -f "$key" -q -N ""
        just log info "Created deploy key" file "$key"
    fi
    IDENTITY="$(cat "$key")"$'\n' KNOWN_HOSTS="{{ github_known_hosts }}" yq --null-input '
        .apiVersion = "v1" |
        .kind = "Secret" |
        .metadata.name = "git-ssh-key" |
        .metadata.namespace = "flux-system" |
        .stringData.identity = strenv(IDENTITY) |
        .stringData.known_hosts = strenv(KNOWN_HOSTS)
    ' | sops encrypt --filename-override "$secret" /dev/stdin > "$secret.tmp"
    mv "$secret.tmp" "$secret"
    just log info "Created encrypted deploy key Secret" file "$secret"
    just log info "Add this public key to the GitHub repository as a read-only deploy key:"
    cat "$key.pub"

[doc('Check that everything a cluster needs for bootstrapping is in place')]
[group('bootstrap')]
doctor cluster: (require cluster)
    rc=0
    ok() { just log info "ok" check "$1"; }
    fail() { just log error "$2" check "$1"; rc=1; }
    warn() { just log warn "$2" check "$1"; }

    age_key="${SOPS_AGE_KEY_FILE:-}"
    if [[ -n "$age_key" && -f "$age_key" ]]; then
        ok "age key"
        if grep -qF "$(age-keygen -y "$age_key")" "{{ sops_config }}"; then
            ok "age key in .sops.yaml"
        else
            fail "age key in .sops.yaml" "public key is not a recipient in .sops.yaml"
        fi
    else
        fail "age key" "missing, run: just bootstrap init {{ cluster }}"
    fi

    secret="{{ bootstrap_dir }}/{{ cluster }}/deploy-key.sops.yaml"
    if [[ ! -f "$secret" ]]; then
        fail "deploy key Secret" "missing, run: just bootstrap init {{ cluster }}"
    elif [[ "$(sops filestatus "$secret" | jq -r '.encrypted')" != "true" ]]; then
        fail "deploy key Secret" "not encrypted"
    else
        ok "deploy key Secret"
    fi

    cdir="{{ talos_dir }}/{{ cluster }}"
    ok "topf.yaml"
    if [[ -f "$cdir/secrets.sops.yaml" ]]; then
        ok "Talos secrets bundle"
    else
        warn "Talos secrets bundle" "missing, 'just bootstrap talos {{ cluster }}' will create it"
    fi
    for f in talosconfig kubeconfig; do
        if [[ -f "$cdir/$f" ]]; then
            ok "$f"
        else
            warn "$f" "missing, 'just bootstrap talos {{ cluster }}' will create it"
        fi
    done

    [[ "$rc" == 0 ]] && just log info "All good" cluster "{{ cluster }}"
    exit "$rc"

[doc('Bootstrap the Talos cluster')]
[group('bootstrap')]
talos cluster: (require cluster) (talos-secret cluster) (talos-apply cluster) (talos-talosconfig cluster) (talos-kubeconfig cluster)

[doc('Bootstrap apps into the Talos cluster')]
[group('bootstrap')]
apps cluster: (require cluster) (require-kubeconfig cluster) (apps-ready cluster) (apps-namespaces cluster) (apps-secrets cluster) (apps-crds cluster) (apps-helm cluster)
    just log info "Cluster is bootstrapped — Flux will start syncing the Git repository" cluster "{{ cluster }}"

# No sops call or existence guard is needed: the bundle is stored already
# encrypted with the repo's age recipient, and existing bundles are left
# untouched.
[private]
talos-secret cluster:
    cd "{{ talos_dir }}/{{ cluster }}"
    just log info "Generating secrets" stage "{{ recipe_name() }}" cluster "{{ cluster }}"
    topf secrets --confirm=false > /dev/null

[private]
talos-apply cluster:
    cd "{{ talos_dir }}/{{ cluster }}"
    just log info "Applying Talos config and bootstrapping" stage "{{ recipe_name() }}" cluster "{{ cluster }}"
    topf apply --auto-bootstrap --confirm=false

[private]
talos-talosconfig cluster:
    cd "{{ talos_dir }}/{{ cluster }}"
    just log info "Generating talosconfig" stage "{{ recipe_name() }}" cluster "{{ cluster }}"
    topf talosconfig > talosconfig

# topf issues short-lived admin certs by default; 8760h keeps the
# kubeconfig usable long-term.
[private]
talos-kubeconfig cluster:
    cd "{{ talos_dir }}/{{ cluster }}"
    just log info "Fetching kubeconfig" stage "{{ recipe_name() }}" cluster "{{ cluster }}"
    topf kubeconfig --validity 8760h > kubeconfig

# Wait until nodes register as Ready=False. They only become Ready=True once the CNI is healthy.
[private]
apps-ready cluster:
    export KUBECONFIG="{{ talos_dir }}/{{ cluster }}/kubeconfig"
    just log info "Waiting for nodes to register as Ready=False" stage "{{ recipe_name() }}" cluster "{{ cluster }}"
    if ! kubectl wait nodes --for=condition=Ready=True --all --timeout=10s &>/dev/null; then
        deadline=$((SECONDS + 600))
        until kubectl wait nodes --for=condition=Ready=False --all --timeout=10s &>/dev/null; do
            if (( SECONDS >= deadline )); then
                just log fatal "Timed out waiting for nodes to register"
            fi
            just log info "Nodes not available, waiting for nodes to be available. Retrying in 5 seconds..."
            sleep 5
        done
    fi

# Applies the cluster's own namespace manifests, so labels and annotations
# (such as Flux's prune protection) match what Flux applies later.
[private]
apps-namespaces cluster:
    export KUBECONFIG="{{ talos_dir }}/{{ cluster }}/kubeconfig"
    just log info "Applying namespaces" stage "{{ recipe_name() }}" cluster "{{ cluster }}"
    for file in "{{ kubernetes_dir }}/infrastructure/{{ cluster }}"/*/namespace.yaml; do
        ns="$(yq '.metadata.name' "$file")"
        if kubectl apply --server-side --filename "$file" &>/dev/null; then
            just log info "Namespace applied" namespace "$ns"
        else
            just log fatal "Failed to apply namespace" namespace "$ns"
        fi
    done

# Decrypts and applies every Secret in bootstrap/<cluster>/, refusing any file
# that is not encrypted. Each file sets its own namespace.
[private]
apps-secrets cluster:
    export KUBECONFIG="{{ talos_dir }}/{{ cluster }}/kubeconfig"
    just log info "Applying secrets" stage "{{ recipe_name() }}" cluster "{{ cluster }}"
    shopt -s nullglob
    secrets=("{{ bootstrap_dir }}/{{ cluster }}"/*.sops.yaml)
    if (( ${#secrets[@]} == 0 )); then
        just log fatal "No secrets found, run: just bootstrap init {{ cluster }}" dir "{{ bootstrap_dir }}/{{ cluster }}"
    fi
    for secret in "${secrets[@]}"; do
        name="$(basename "$secret" .sops.yaml)"
        if [[ "$(sops filestatus "$secret" | jq -r '.encrypted')" != "true" ]]; then
            just log fatal "Refusing to apply a secret that is not encrypted" file "$secret"
        fi
        if sops decrypt "$secret" | kubectl apply --server-side --filename - &>/dev/null; then
            just log info "Secret applied" resource "$name"
        else
            just log fatal "Failed to apply secret" resource "$name"
        fi
    done

[private]
apps-crds cluster:
    export KUBECONFIG="{{ talos_dir }}/{{ cluster }}/kubeconfig" CLUSTER="{{ cluster }}" KUBERNETES_DIR="{{ kubernetes_dir }}"
    just log info "Applying CRDs" stage "{{ recipe_name() }}" cluster "{{ cluster }}"
    if ! helmfile --file "{{ bootstrap_dir }}/helmfile/crds.yaml" template --quiet | yq eval-all --exit-status 'select(.kind == "CustomResourceDefinition")' | kubectl apply --server-side --force-conflicts --filename -; then
        just log fatal "Failed to apply CRDs"
    fi

[private]
apps-helm cluster:
    export KUBECONFIG="{{ talos_dir }}/{{ cluster }}/kubeconfig" CLUSTER="{{ cluster }}" KUBERNETES_DIR="{{ kubernetes_dir }}"
    just log info "Syncing helmfile" stage "{{ recipe_name() }}" cluster "{{ cluster }}"
    if ! helmfile --file "{{ bootstrap_dir }}/helmfile/apps.yaml" sync --hide-notes; then
        just log fatal "Failed to sync helmfile"
    fi

[private]
require cluster:
    just require-cluster "{{ cluster }}"

[private]
require-kubeconfig cluster:
    if [[ ! -f "{{ talos_dir }}/{{ cluster }}/kubeconfig" ]]; then
        just log fatal "No kubeconfig for cluster, run: just bootstrap talos {{ cluster }}" cluster "{{ cluster }}"
    fi
