#!/bin/zsh
set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
legacy_dir="$(mktemp -d /tmp/cauco-legacy-worktree.XXXXXX)"
store_dir="$(mktemp -d /tmp/cauco-legacy-store.XXXXXX)"
store_path="$store_dir/legacy.store"
cleanup() {
  git -C "$repo_dir" worktree remove "$legacy_dir" --force >/dev/null 2>&1 || true
  rm -rf -- "$store_dir"
}
trap cleanup EXIT

git -C "$repo_dir" worktree add --detach "$legacy_dir" c9f749c >/dev/null
cp "$repo_dir/scripts/legacy_migration_fixture.swift" "$legacy_dir/CAUCO AI/CAUCO AITests/LocalProjectWorkspaceTests.swift"

TEST_RUNNER_CAUCO_MIGRATION_STORE_PATH="$store_path" xcodebuild \
  -project "$legacy_dir/CAUCO AI/CAUCO AI.xcodeproj" \
  -scheme 'CAUCO AI' -sdk macosx -configuration Debug test \
  -only-testing:'CAUCO AITests/LegacyMigrationFixtureTests' \
  -resultBundlePath "${store_path}.legacy.xcresult" CODE_SIGNING_ALLOWED=NO

xcrun xcresulttool get test-results summary --path "${store_path}.legacy.xcresult"

TEST_RUNNER_CAUCO_MIGRATION_STORE_PATH="$store_path" xcodebuild \
  -project "$repo_dir/CAUCO AI/CAUCO AI.xcodeproj" \
  -scheme 'CAUCO AI' -sdk macosx -configuration Debug test \
  -only-testing:'CAUCO AITests/ConversationLegacyMigrationVerificationTests' \
  -resultBundlePath "${store_path}.current.xcresult" CODE_SIGNING_ALLOWED=NO

xcrun xcresulttool get test-results summary --path "${store_path}.current.xcresult"
