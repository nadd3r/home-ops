set no-exit-message
set quiet
set shell := ['bash', '-euo', 'pipefail', '-c']
set script-interpreter := ['bash', '-euo', 'pipefail']
set default-list
set default-script

talos_dir := justfile_dir() + '/talos'

[doc('Force Flux to pull in changes from your Git repository')]
[group('kube')]
reconcile cluster: (require cluster) (require-kubeconfig cluster)
    flux --kubeconfig "{{ talos_dir }}/{{ cluster }}/kubeconfig" --namespace flux-system \
        reconcile kustomization flux-system --with-source

[doc('Validate the manifests Flux would apply to a cluster with kubeconform')]
[group('kube')]
validate cluster: (require cluster)
    "{{ justfile_dir() }}/scripts/kubeconform.sh" "{{ cluster }}"

# Prints shell commands; pipe them into your shell to point kubectl, flux and
# talosctl at a cluster:
#   fish:     just kube env production | source
#   bash/zsh: eval "$(just kube env production)"
# The shell is taken from $SHELL unless given.
[arg('shell', pattern='|bash|zsh|sh|fish')]
[doc('Print commands that set KUBECONFIG and TALOSCONFIG for a cluster')]
[group('kube')]
env cluster shell='': (require cluster)
    dir="{{ talos_dir }}/{{ cluster }}"
    for f in kubeconfig talosconfig; do
        [[ -f "$dir/$f" ]] || just log warn "File does not exist yet, run: just bootstrap talos {{ cluster }}" file "$dir/$f"
    done
    shell="{{ shell }}"
    shell="${shell:-$(basename "${SHELL:-bash}")}"
    if [[ "$shell" == fish ]]; then
        printf "set -gx KUBECONFIG '%s';\nset -gx TALOSCONFIG '%s';\n" "$dir/kubeconfig" "$dir/talosconfig"
    else
        printf "export KUBECONFIG='%s';\nexport TALOSCONFIG='%s';\n" "$dir/kubeconfig" "$dir/talosconfig"
    fi

[private]
require cluster:
    just require-cluster "{{ cluster }}"

[private]
require-kubeconfig cluster:
    if [[ ! -f "{{ talos_dir }}/{{ cluster }}/kubeconfig" ]]; then
        just log fatal "No kubeconfig for cluster, run: just bootstrap talos {{ cluster }}" cluster "{{ cluster }}"
    fi
