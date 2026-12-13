#!/bin/sh
# Xcode Cloud runs this after each xcodebuild action. When the action exported an archive for
# TestFlight, it writes the testers' "What to test" (apple/TestFlight/WhatToTest.<locale>.txt,
# which Xcode Cloud reads next) from the app's latest changes, so the notes follow each build.
# Best effort: notes never fail a build.
set -u

[ -n "${CI_APP_STORE_SIGNED_APP_PATH:-}" ] || exit 0

repo="${CI_PRIMARY_REPOSITORY_PATH:?}"

# Xcode Cloud clones with a shallow history; the notes need the app's recent commits.
if [ "$(git -C "$repo" rev-parse --is-shallow-repository)" = true ]; then
  git -C "$repo" fetch --quiet --deepen 300 || echo "warning: could not deepen the clone; the TestFlight notes may be short" >&2
fi

notes=$(sh "$repo/apple/ci_scripts/testflight_notes.sh" "$repo") || {
  echo "warning: TestFlight notes not written" >&2
  exit 0
}

mkdir -p "$repo/apple/TestFlight"
for locale in fr-FR en-US; do
  printf '%s\n' "$notes" > "$repo/apple/TestFlight/WhatToTest.$locale.txt"
done
printf 'TestFlight notes:\n%s\n' "$notes"
