#!/bin/bash
# Signs the app from the inside out: first the code inside Sparkle.framework, then the
# framework, then the app. No entitlements are needed (the app is not sandboxed).
#
# The hardened runtime (required for notarization) only loads frameworks signed by the same
# team. An ad hoc signature has no team, so the local build goes without it; the Developer ID
# build has it everywhere.
#
#   Scripts/sign_app.sh <app> -              ad hoc, for this Mac (build_app.sh)
#   Scripts/sign_app.sh <app> <identity> --timestamp   Developer ID (build_release.sh)
set -euo pipefail

APP="$1"
IDENTITY="$2"
EXTRA=()
if [ "$IDENTITY" != "-" ]; then EXTRA+=(--options runtime); fi
if [ "${3:-}" = "--timestamp" ]; then EXTRA+=(--timestamp); fi

sign() {
  codesign --force ${EXTRA[@]+"${EXTRA[@]}"} --sign "$IDENTITY" "$@"
}

FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
if [ -d "$FRAMEWORK" ]; then
  sign "$FRAMEWORK/Versions/B/Autoupdate"
  sign "$FRAMEWORK/Versions/B/Updater.app"
  sign "$FRAMEWORK"
fi
sign "$APP"
codesign --verify --strict --deep "$APP"
