#!/bin/sh
# Xcode Cloud runs this right after the clone, before it looks for the project and its schemes.
# Lineup.xcodeproj is never committed (XcodeGen makes it), so it is made here, signed with the
# team, with the committed package pins of apple/Package.resolved (Xcode Cloud resolves nothing
# by itself).
# The workflow's environment variables give the team (LINEUP_TEAM_ID) and the publisher's
# identity: LINEUP_BUNDLE_ID, LINEUP_APP_GROUP, LINEUP_KEYCHAIN_SERVICE and LINEUP_ID_PREFIX
# (ARCHITECTURE §0). LINEUP_LINK_HOST, or LINEUP_UNIVERSAL_LINKS=YES for the default host,
# turns universal links on; LINEUP_ASSISTANT_NAME makes the assistant's name a Siri synonym.
set -eu

# Every Xcode Cloud workflow archives, and signing at export cannot register the generic
# org.example.lineup: without a bundle id the build would fail only after the whole archive.
if [ -n "${CI_XCODE_CLOUD:-}${CI:-}" ] && [ -z "${LINEUP_BUNDLE_ID:-}" ]; then
  cat >&2 <<'EOF'
error: LINEUP_BUNDLE_ID is not set, so this build would be the generic org.example.lineup.
Xcode Cloud would archive it, then fail at export with "Automatic signing cannot register
bundle identifier org.example.lineup". Stopped before the archive.

Set these in the workflow's environment (Xcode > Integrate > Manage Workflows > the
workflow > Environment), with your own values:
  LINEUP_BUNDLE_ID         your app's bundle id, e.g. com.yourname.lineup
  LINEUP_APP_GROUP         its App Group, e.g. group.com.yourname.lineup
  LINEUP_KEYCHAIN_SERVICE  the Keychain service of the pairing, e.g. the bundle id
  LINEUP_ID_PREFIX         the prefix of the widget and control kinds, e.g. lineup
  LINEUP_LINK_HOST         optional: the host of the universal links
What each one keeps, and the values to reuse over an existing build:
apple/ARCHITECTURE.md, section 0 "Names"
(https://github.com/robinalexandre/lineup/blob/main/apple/ARCHITECTURE.md#0-names).
EOF
  exit 1
fi

# A build for the App Store is installed by everyone: a name set here would be a Siri name of
# the app for all of them, and would sit in the binary. Each user's hub names its assistant.
if [ -n "${LINEUP_ASSISTANT_NAME:-}" ]; then
  echo "warning: LINEUP_ASSISTANT_NAME is set (workflow ${CI_WORKFLOW:-?}): it becomes a Siri name of the app for everyone who installs this build. Leave it out of a workflow that builds for the App Store." >&2
fi

team="${LINEUP_TEAM_ID:?set LINEUP_TEAM_ID in the Xcode Cloud workflow environment}"

cd "${CI_PRIMARY_REPOSITORY_PATH:?}/apple"

command -v xcodegen >/dev/null 2>&1 || brew install xcodegen

{
  printf '%s\n' \
    "DEVELOPMENT_TEAM = $team" \
    'CODE_SIGN_STYLE = Automatic' \
    'CODE_SIGN_IDENTITY = Apple Development' \
    'LINEUP_SIGNED = YES'
  if [ -n "${LINEUP_BUNDLE_ID:-}" ]; then printf 'LINEUP_BUNDLE_ID = %s\n' "$LINEUP_BUNDLE_ID"; fi
  if [ -n "${LINEUP_APP_GROUP:-}" ]; then printf 'LINEUP_APP_GROUP = %s\n' "$LINEUP_APP_GROUP"; fi
  if [ -n "${LINEUP_KEYCHAIN_SERVICE:-}" ]; then printf 'LINEUP_KEYCHAIN_SERVICE = %s\n' "$LINEUP_KEYCHAIN_SERVICE"; fi
  if [ -n "${LINEUP_ID_PREFIX:-}" ]; then printf 'LINEUP_ID_PREFIX = %s\n' "$LINEUP_ID_PREFIX"; fi
  if [ -n "${LINEUP_ASSISTANT_NAME:-}" ]; then printf 'LINEUP_ASSISTANT_NAME = %s\n' "$LINEUP_ASSISTANT_NAME"; fi
  if [ -n "${LINEUP_LINK_HOST:-}" ]; then
    printf 'LINEUP_LINK_HOST = %s\nLINEUP_UNIVERSAL_LINKS = YES\n' "$LINEUP_LINK_HOST"
  elif [ "${LINEUP_UNIVERSAL_LINKS:-}" = YES ]; then
    printf 'LINEUP_UNIVERSAL_LINKS = YES\n'
  fi
} > Config/Signing.xcconfig

xcodegen generate

pins=Lineup.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
mkdir -p "$pins"
cp Package.resolved "$pins/Package.resolved"

# SwiftTerm generates two of its files with a build plugin, which Xcode runs only once someone
# approved it in a dialog. Package.resolved pins the exact commit, reviewed before it changes.
# "Validatation" is how Xcode spells the key.
if [ -n "${CI_XCODE_CLOUD:-}" ]; then
  defaults write com.apple.dt.Xcode IDESkipPackagePluginFingerprintValidatation -bool YES
fi
