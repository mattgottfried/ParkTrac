#!/bin/bash
# Joins the passholder tools to the passholder UX work, without committing or pushing anything.
# Run it on a copy of this branch with nothing uncommitted:
#   bash docs/passholder-integration/combine.sh [branch that has the UX work]
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
ux=${1:-origin/feature/passholder-ux}
kit=docs/passholder-integration
[ -z "$(git status --porcelain)" ] || { echo "Commit or stash your changes first."; exit 1; }

git merge --no-commit --no-ff "$ux" || true
git rev-parse -q --verify MERGE_HEAD > /dev/null || { echo "Nothing to merge from $ux."; exit 1; }

# The UX branch replaced these screens; what the tools add to them is in hooks.patch
theirs="ParkTrac/ContentView.swift ParkTrac/Views/Settings/PassSavingsView.swift ParkTrac/Views/Stats/SpendingView.swift ParkTrac/Views/Stats/LocationPickerView.swift TestFlight/WhatToTest.en-US.txt"
work=$(mktemp -d)
git diff --name-only --diff-filter=U | sort -u | while read -r file; do
  if [[ " $theirs " == *" $file "* ]]; then
    git checkout -q --theirs -- "$file"
  else
    # Both sides' changes. Where they touch the same lines: the UX branch's map, which moved its
    # refresh work to LiveUpdates, and this branch's version of everything else.
    side=--ours; [[ "$file" == */ParkMapView.swift ]] && side=--theirs
    for stage in 1 2 3; do git show ":$stage:$file" > "$work/$stage"; done
    git merge-file -q "$side" -p "$work/2" "$work/1" "$work/3" > "$file"
  fi
  git add -- "$file"; echo "settled $file"
done
for file in $theirs; do git checkout -q MERGE_HEAD -- "$file"; done

# The two files that meet the logging forms and the savings ledger, their tests, and the tester notes
cp $kit/PocketForms.swift $kit/PocketRows.swift ParkTrac/Pocket/
cp $kit/PocketFormTests.swift ParkTracTests/
cp $kit/PocketFlowTests.swift ParkTracUITests/
cp $kit/WhatToTest.en-US.txt TestFlight/
git add ParkTrac/Pocket ParkTracTests ParkTracUITests TestFlight
if [ "${SKIP_HOOKS:-}" != 1 ]; then git apply --index --3way $kit/hooks.patch; fi
echo "Joined. Build, test, then commit."
