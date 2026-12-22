#!/usr/bin/env bash
# The Metal transcript's differential check (webviews/src/agent-session/acpmux/sim/metal/README.md): the same
# chats drive React's transcript and the Metal one, their rows are compared after every record, and the Metal
# frames are checked for overlap, overflow and blank bands.
#
#   scripts/cmux-next/metal-transcript-diff.sh fleet [SHA]   the whole check on the fleet: the React half on
#                                                            Linux (bun) and the comparison on a Mac (Swift)
#   scripts/cmux-next/metal-transcript-diff.sh driver ARGS   the bun driver; AgentPaneMetalDiffTests runs it
#                                                            and answers its replays (never run by hand)
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
mode="${1:-}"
shift || true

case "$mode" in
  driver)
    # The Swift test's child: find the pinned bun as ensure-web-bundles.sh installs it, else any bun on the host.
    pin="$(python3 -I "$root/scripts/webviews_bun_version.py" "$root/webviews/package.json")"
    cache="${CMUX_CI_CACHE_DIR:-$HOME/Library/Caches/cmux-ci}"
    for dir in /usr/local/bin /opt/homebrew/bin "$HOME/.bun/bin" "$cache/tools/bun-$pin/bin"; do
      [ -x "$dir/bun" ] && PATH="$dir:$PATH"
    done
    export PATH
    command -v bun > /dev/null || { echo "metal-transcript-diff: no bun on this host" >&2; exit 3; }
    # The suites' cases start drivers at once: one installs, the others wait for its lock (perl's flock: macOS
    # ships no flock(1)), then find node_modules current.
    perl -MFcntl=:flock -e 'open(my $f, ">>", shift) or die $!; flock($f, LOCK_EX) or die $!; exec @ARGV or die $!' \
      "${TMPDIR:-/tmp}/metal-transcript-diff-$(printf %s "$root" | cksum | cut -d" " -f1).lock" /bin/bash -c ". '$root/scripts/cmux-next/lib/webviews-install.sh' && webviews_install '$root/webviews'" >&2
    cd "$root/webviews"
    exec bun scripts/metal-diff.ts "$@"
    ;;
  fleet)
    sha="${1:-$(git -C "$root" rev-parse HEAD)}"
    [ "${#sha}" -eq 40 ] || sha="$(git -C "$root" rev-parse "$sha")"
    suites="AgentPaneMetalDiffFixtureTests,AgentPaneMetalDiffSeedTestsA,AgentPaneMetalDiffSeedTestsB,AgentPaneMetalDiffSeedTestsC,AgentPaneMetalDiffSeedTestsD"
    echo "React half (bun, Linux) and comparison (Swift, Mac) at $sha" >&2
    cd "$root"
    cmux-ci test --ref "$sha" --timeout 1800 -- 'cd webviews && bun test test/metal-diff.test.ts' &
    react=$!
    status=0
    cmux-ci run --class light --script scripts/ci/run-swift-testing-suites.sh --ref "$sha" \
      --key "metal-transcript-diff-${sha:0:12}" --arg=Packages/macOS/CmuxNext \
      --env "CMUX_SWIFT_TEST_SUITES=$suites" --timeout 7200 || status=$?
    wait "$react" || status=$((status == 0 ? $? : status))
    exit "$status"
    ;;
  *)
    sed -n '2,10p' "$0" >&2
    exit 2
    ;;
esac
