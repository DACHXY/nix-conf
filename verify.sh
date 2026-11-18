#!/usr/bin/env bash
# Targeted eval of every host — fast check that nothing breaks eval.
# NOTE: `nix flake check` is the full gate but builds every host; this script
# is the fast eval-only variant for iteration.
set -euo pipefail
fail=0
for h in dn-cc dn-cscc dn-gcp dn-server dn-workstation generic generic-desktop; do
  if nix eval --no-warn-dirty .#nixosConfigurations."$h".config.system.build.toplevel.drvPath >/dev/null 2>&1; then
    echo "OK  $h"
  else
    echo "FAIL $h"; fail=1
  fi
done
for h in dn-notebook; do
  if nix eval --no-warn-dirty .#darwinConfigurations."$h".config.system.build.toplevel.drvPath >/dev/null 2>&1; then
    echo "OK  $h"
  else
    echo "FAIL $h"; fail=1
  fi
done
exit $fail
