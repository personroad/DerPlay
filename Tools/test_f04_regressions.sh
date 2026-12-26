#!/usr/bin/env bash
# Independent F04 regression evidence. Apple mode adds actual iPhoneOS
# boundary compilation and macOS protocol/codec smoke; never substitutes for
# the four production link modes or physical route/quality acceptance.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:?usage: test_f04_regressions.sh OUTPUT_DIR [--apple]}"
mode="${2:-}"
[[ -z "$mode" || "$mode" == --apple ]] || { echo "unknown mode: $mode" >&2; exit 2; }
[[ $# -le 2 ]] || exit 2
mkdir -p "$out"
out="$(cd "$out" && pwd)"
if [[ -n "$(ls -A "$out")" ]]; then
  echo "F04 requires a fresh evidence directory" >&2
  exit 2
fi
cd "$root"
commit="$(git rev-parse HEAD)"
if [[ -n "${GITHUB_SHA:-}" && "$commit" != "$GITHUB_SHA" ]]; then
  printf 'F04 checkout mismatch (expected %s, got %s)\n' "$GITHUB_SHA" "$commit" >&2
  exit 2
fi
printf '%s\n' "$commit" > "$out/commit.txt"
profile="${mode#--}"
{
  printf 'profile=%s\nshard=%s\n' "${profile:-portable}" "${DERPLAY_F04_SHARD:-1/1}"
  printf 'tree=%s\n' "$(git rev-parse "$commit^{tree}")"
  printf 'host_os=%s\nhost_arch=%s\n' "$(uname -s)" "$(uname -m)"
  if git diff --quiet "$commit" --; then
    echo 'tracked_sources=clean'
  else
    echo 'tracked_sources=modified'
  fi
} > "$out/environment.txt"
printf 'gate\texit_code\n' > "$out/results.tsv"
shard="${DERPLAY_F04_SHARD:-1/1}"
[[ "$shard" =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]] || { echo 'invalid F04 shard' >&2; exit 2; }
shard_index="${BASH_REMATCH[1]}"; shard_count="${BASH_REMATCH[2]}"
(( shard_index <= shard_count && shard_count <= 4 )) || exit 2
gate_index=0
run_gate() {
  local name="$1" rc=0 limit=300; shift
  gate_index=$((gate_index+1))
  (( (gate_index-1)%shard_count+1 == shard_index )) || return 0
  case "$name" in apple-codec-smoke|apple-media-setup|apple-pxc-session) limit=900;; esac
  python3 -u Tools/ci_run.py --name "$name" --timeout "$limit" --log "$out/$name.log" -- "$@" || rc=$?
  printf '%s\t%s\n' "$name" "$rc" | tee -a "$out/results.tsv"
  if [[ "$rc" != 0 ]]; then tail -30 "$out/$name.log"; fi
}
run_gate projection-policy python3 Tools/verify_projection_audio_policy.py
run_gate session-dispatch python3 Tools/test_audio_session_dispatch.py
run_gate pip-lease python3 Tools/test_pip_audio_lease.py
run_gate browser-precision python3 Tools/test_browser_pcm_precision.py
run_gate browser-pcm-wire python3 Tools/test_browser_run_retirement.py
run_gate browser-audio-receive python3 Tools/test_browser_audio_receive.py
run_gate handlebar-volume python3 Tools/test_handlebar_volume_context.py
run_gate capability-admission python3 Tools/test_audio_capability_admission.py
run_gate browser-audio-restart-budget python3 Tools/test_browser_audio_restart_budget.py
run_gate browser-audio-negotiation python3 Tools/test_browser_audio_negotiation.py
run_gate carlife-audio-negotiation python3 Tools/test_carlife_audio_negotiation.py
run_gate projection-session-ownership python3 Tools/test_projection_session_ownership.py
run_gate media-preflight python3 Tools/test_media_setup_preflight.py
run_gate browser-native-pcm python3 Tools/test_browser_native_pcm_path.py
run_gate audio-privacy python3 Tools/test_audio_policy_privacy.py
run_gate negotiated-info bash Tools/test_derplay_dock.sh
if [[ "$mode" == --apple ]]; then
  run_gate apple-codec-smoke bash Tools/test_audio.sh
  run_gate apple-media-setup bash Tools/test_kove450rr_source.sh
  run_gate apple-pxc-session swift test --package-path App/Protocols/EasyConn/Core --filter LinkEndToEndTests
fi
# All gates are independent for diagnostics, but every selected gate is required.
awk -F '\t' 'NR>1 && $2!=0 {failed=1} END {exit failed?1:0}' "$out/results.tsv"
