#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$root/.local/carlink-direct"
manifest="$root/App/Protocols/CarLink/Native/Cargo.toml"
python3 "$root/Tools/test_carlink_resources.py"
mkdir -p "$work"
# Protocol sources are part of this repository, with their original license.
export CARGO_TARGET_DIR="$work/target"
cargo build --locked --release --manifest-path "$manifest" --target aarch64-apple-ios
cat > "$work/output.xcconfig.tmp" <<'EOF'
CARLINK_DIRECT_SWIFT_FLAGS[sdk=iphoneos*] = CARLINK_DIRECT
CARLINK_DIRECT_LINK_FLAGS[sdk=iphoneos*] = "$(SRCROOT)/.local/carlink-direct/target/aarch64-apple-ios/release/libderplay_carlink.a" -lresolv -liconv -framework Security -framework SystemConfiguration
EOF
mv "$work/output.xcconfig.tmp" "$work/output.xcconfig"
