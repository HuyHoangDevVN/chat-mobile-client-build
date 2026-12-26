#!/usr/bin/env bash
# macOS ships Bash 3.2. Wait for both branches even when one fails so no
# installer or test process can overlap the signing or cleanup steps.
set -Eeuo pipefail

mobile="${PRIVATE_ROOT:?}/chat-mobile-client"
shared="$PRIVATE_ROOT/chat-shared-types"
export BUNDLE_GEMFILE="$mobile/Gemfile"
cd "$mobile"

timed() {
  local label=$1 started=$SECONDS
  shift
  echo "Starting $label"
  "$@"
  echo "Finished $label in $((SECONDS - started))s"
}

parallel() {
  local first second rc=0
  "$1" &
  first=$!
  "$2" &
  second=$!
  wait "$first" || rc=$?
  wait "$second" || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "::error::Preparation failed ($1 / $2)"
    exit "$rc"
  fi
}

javascript_dependencies() {
  timed 'Shared types install' npm --prefix "$shared" ci --no-audit --no-fund --prefer-offline
  timed 'Shared types build' npm --prefix "$shared" run build
  timed 'Mobile install' npm ci --no-audit --no-fund --prefer-offline
}

native_dependencies() {
  if ! command -v ccache >/dev/null 2>&1; then
    HOMEBREW_NO_AUTO_UPDATE=1 timed 'ccache install' brew install ccache
  fi
  # The checkout's .bundle/config takes precedence over BUNDLE_PATH.
  # Override only the install path in this disposable checkout.
  bundle config set --local path "$HOME/.bundle-cache"
  timed 'Ruby gems' bundle install --jobs 4 --retry 3
}

check_and_prepare_pods() {
  timed 'TypeScript' npm run typecheck
  timed 'CocoaPods' bundle exec pod install --project-directory=ios
}

test_mobile() {
  # Use one Jest process while TypeScript and CocoaPods run on the same Mac.
  # Some suites leave timers running after reporting results. Jest still
  # runs every suite and exits with the test result, including failures.
  timed 'Jest' npm test -- --ci --runInBand --forceExit
}

parallel javascript_dependencies native_dependencies
parallel test_mobile check_and_prepare_pods
