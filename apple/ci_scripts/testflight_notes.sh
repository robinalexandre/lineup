#!/bin/sh
# Prints the testers' "What to test" for the commit checked out in the repository given as $1
# (default: the current one): the latest feat, fix and perf pull requests that touched apple/,
# newest first, kept under the 1,000 bytes TestFlight accepts (it drops longer notes).
# ci_post_xcodebuild.sh writes it for each TestFlight build; run it by hand to see the notes.
set -eu

repo="${1:-$(git rev-parse --show-toplevel)}"

NOTES_HEADER="Build ${CI_BUILD_NUMBER:-local} · $(git -C "$repo" log -1 --format='%h · %cs')
Latest app changes, newest first:"
export NOTES_HEADER

git -C "$repo" log --format='%s' -n 80 -- apple/ |
  sed -n -E 's/^(feat|fix|perf)(\(([^)]*)\))?!?: (.*)$/• \3: \4/p' |
  sed -E 's/^• : /• /' |
  grep -v -E '^• (ci|tests?|deps|release): ' |
  LC_ALL=C awk -v max=1000 '
    BEGIN { out = ENVIRON["NOTES_HEADER"]; n = length(out) }
    { if (n + 1 + length($0) > max) exit; out = out "\n" $0; n += 1 + length($0) }
    END { print out }'
