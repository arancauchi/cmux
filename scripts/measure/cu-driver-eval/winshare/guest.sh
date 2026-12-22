#!/bin/bash
# Runs in the guest's login session (guest-start.sh, CU_EVAL_RUNNER). Arguments: reps=, drivers=, electron=, then sections=.
set -uo pipefail
root="$CU_DRIVER_EVAL_ROOT"; here="$root/scripts/measure/cu-driver-eval/winshare"; bin="$HOME/cu-eval/winshare-bin"; out="$root/artifacts/cu-driver-eval"; mkdir -p "$out"
sections=""; for a in "$@"; do case "$a" in sections=*) sections="${a#sections=}";; esac; done
bash "$here/fetch.sh" "$bin" "$root/scripts/measure/cu-driver-eval/pins.json"
$CU_DRIVER_EVAL_GRANT /bin/bash "$bin/WinShare" /usr/sbin/screencapture "$(xcrun --find python3 2>/dev/null || echo /usr/bin/python3)"
sw_vers >"$out/sw_vers.txt"; sysctl -n machdep.cpu.brand_string >>"$out/sw_vers.txt"
python3 -I "$here/probe.py" "$bin" "$out" "$sections"; rc=$?
cp /tmp/*.log "$out/" 2>/dev/null
tar -czf "$root/artifacts/cu-driver-eval.tgz" -C "$root/artifacts" cu-driver-eval
exit $rc
