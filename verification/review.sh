#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
stack "$@" sdist --tar-dir "$work"
tar -xzf "$work/synaphe-ai-0.1.0.0.tar.gz" -C "$work"
mkdir "$work/app"
cp -R examples/review/{Main.hs,domain,synaphe-ai-review.cabal} "$work/app/"
cp stack.yaml.lock "$work/"
sed 's/^  - \.$/  - app\n  - synaphe-ai-0.1.0.0/' stack.yaml > "$work/stack.yaml"
cd "$work"
stack "$@" run synaphe-ai-review
