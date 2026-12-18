set no-exit-message
set quiet
set shell := ['bash', '-euo', 'pipefail', '-c']
set script-interpreter := ['bash', '-euo', 'pipefail']
set default-list
set default-script

talos_dir := source_directory()

# Every recipe takes the cluster (a folder in talos/) as its first argument and
# runs topf from that folder. Day-2 apply/upgrade recipes rely on topf's
# built-in diff-and-confirm prompt; only the destructive reset recipes disable
# it in favour of just's own confirmation.

[doc('Apply Talos config to all nodes (shows a diff and asks first)')]
[group('talos')]
apply cluster: (require cluster)
    cd "{{ talos_dir }}/{{ cluster }}"
    topf apply

[arg('mode', pattern='auto|reboot|no-reboot|staged|try')]
[doc('Apply Talos config to a node (shows a diff and asks first)')]
[group('talos')]
apply-node cluster node mode='auto': (require cluster)
    cd "{{ talos_dir }}/{{ cluster }}"
    topf apply --nodes-filter "^{{ node }}$" --mode "{{ mode }}"

[doc('Show pending config changes without applying them')]
[group('talos')]
diff cluster: (require cluster)
    cd "{{ talos_dir }}/{{ cluster }}"
    topf apply --dry-run

[doc('List all nodes and their current state')]
[group('talos')]
nodes cluster: (require cluster)
    cd "{{ talos_dir }}/{{ cluster }}"
    topf nodes

[doc('Render Talos machine configs to talos/<cluster>/rendered')]
[group('talos')]
render cluster: (require cluster)
    cd "{{ talos_dir }}/{{ cluster }}"
    topf render --output ./rendered

[confirm("This will destroy the " + cluster + " cluster and reset all its nodes to maintenance mode — continue? [y/N]")]
[doc('Reset all nodes back to maintenance mode (DESTRUCTIVE)')]
[group('talos')]
reset cluster: (require cluster)
    cd "{{ talos_dir }}/{{ cluster }}"
    topf reset --confirm=false

[confirm("This will reset node " + node + " of the " + cluster + " cluster to maintenance mode — continue? [y/N]")]
[doc('Reset a single node back to maintenance mode (DESTRUCTIVE)')]
[group('talos')]
reset-node cluster node: (require cluster)
    cd "{{ talos_dir }}/{{ cluster }}"
    topf reset --nodes-filter "^{{ node }}$" --confirm=false

# topf intentionally does not manage Kubernetes upgrades
[doc('Upgrade Kubernetes')]
[group('talos')]
upgrade-k8s cluster: (require cluster)
    cd "{{ talos_dir }}/{{ cluster }}"
    if [[ ! -f talosconfig ]]; then
        just log fatal "No talosconfig for cluster, run: just bootstrap talos {{ cluster }}" cluster "{{ cluster }}"
    fi
    talosctl --talosconfig ./talosconfig \
        --nodes "$(yq '[.nodes[] | select(.role == "control-plane")][0].ip' topf.yaml)" \
        upgrade-k8s --to "$(yq '.kubernetesVersion' topf.yaml)"

[doc('Upgrade Talos on all nodes, one at a time (asks first)')]
[group('talos')]
upgrade cluster: (require cluster)
    cd "{{ talos_dir }}/{{ cluster }}"
    topf upgrade

[doc('Upgrade Talos on a single node (asks first)')]
[group('talos')]
upgrade-node cluster node: (require cluster)
    cd "{{ talos_dir }}/{{ cluster }}"
    topf upgrade --nodes-filter "^{{ node }}$"

[private]
require cluster:
    just require-cluster "{{ cluster }}"
