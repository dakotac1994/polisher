#!/usr/bin/env bash
# Run the Polisher unit tests.
#
# WHY A WRAPPER: `swift test` needs a test framework, and the two candidate
# frameworks are installed in different places:
#
#   * XCTest.framework ships only with full Xcode.app, under
#     <platform>/Developer/Library/Frameworks. The Command Line Tools do NOT
#     have it — `swift test` there failed with "no such module 'XCTest'", so
#     the suite had no runnable tests on a CLT-only machine (and CI was the
#     only place they could run at all).
#   * swift-testing (Testing.framework) ships with BOTH, but in the CLT it
#     lives in <CLT>/Library/Developer/Frameworks, outside the platform
#     directory SwiftPM searches. At runtime it also needs two rpaths:
#     Testing.framework itself and lib_TestingInterop.dylib.
#
# The suite is written against swift-testing (see
# Tests/PolisherCoreTests/PolisherCoreTests.swift), so this script adds the
# CLT-only search path and rpaths when full Xcode is not installed, and
# otherwise runs exactly the plain command CI runs.
set -euo pipefail
cd "$(dirname "$0")/.."

CLT_FRAMEWORKS="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
CLT_LIB="/Library/Developer/CommandLineTools/Library/Developer/usr/lib"

platform=$(xcrun --show-sdk-platform-path 2>/dev/null || true)
if [[ -n "$platform" && -d "$platform/Developer/Library/Frameworks/Testing.framework" ]]; then
  # Full Xcode: SwiftPM finds swift-testing in the platform directory on its own.
  exec swift test "$@"
fi

if [[ ! -d "$CLT_FRAMEWORKS/Testing.framework" ]]; then
  echo "error: no swift-testing framework found — cannot run the unit tests." >&2
  echo "  looked in: ${platform:-<platform path unavailable>}/Developer/Library/Frameworks" >&2
  echo "          and: $CLT_FRAMEWORKS" >&2
  echo "Install full Xcode, or the Command Line Tools package that includes swift-testing." >&2
  exit 1
fi

echo "note: Command Line Tools only — pointing SwiftPM at the CLT swift-testing framework." >&2
exec swift test \
  -Xswiftc -F -Xswiftc "$CLT_FRAMEWORKS" \
  -Xlinker -rpath -Xlinker "$CLT_FRAMEWORKS" \
  -Xlinker -rpath -Xlinker "$CLT_LIB" \
  "$@"
