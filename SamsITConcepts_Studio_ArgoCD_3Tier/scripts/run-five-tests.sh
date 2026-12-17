#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
for n in 1 2 3 4 5; do
  bash scripts/release.sh "v$n.0.0"
  bash scripts/verify.sh "v$n.0.0"
done
