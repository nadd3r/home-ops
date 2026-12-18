#!/usr/bin/env -S just --justfile

set minimum-version := '1.55.0'

set default-list
set default-script
set lazy
set no-exit-message
set quiet
set script-interpreter := ['bash', '-euo', 'pipefail']
set shell := ['bash', '-euo', 'pipefail', '-c']

[group('Bootstrap')]
mod? bootstrap "bootstrap"

[group('Kube')]
mod? kube "kubernetes"

[group('Talos')]
mod? talos "talos"

[doc('Lint the GitHub Actions workflows with actionlint and zizmor')]
[group('CI')]
lint:
    actionlint
    zizmor .github/workflows

# Arguments are passed through positionally so values containing spaces stay
# intact: just log info "message" key "some value"
[positional-arguments]
[private]
log lvl msg *args:
    gum log -t rfc3339 -s -l "$1" "${@:2}"

# A cluster is a folder under talos/ holding a topf.yaml, with a matching
# folder under kubernetes/clusters/. Modules call this before doing anything.
[private]
require-cluster cluster:
    root="{{ justfile_dir() }}"
    if [[ -n "{{ cluster }}" && -f "$root/talos/{{ cluster }}/topf.yaml" && -d "$root/kubernetes/clusters/{{ cluster }}" ]]; then
        exit 0
    fi
    clusters="$(find "$root/talos" -mindepth 2 -maxdepth 2 -name topf.yaml -printf '%h\n' | xargs -rn1 basename | sort | paste -sd, -)"
    just log fatal "Unknown cluster" cluster "{{ cluster }}" available "${clusters:-none}"
