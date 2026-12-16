#!/usr/bin/env bash
set -euo pipefail

clips=$(cd -- "${1:?Usage: bash tools/haptics/run.sh CLIPS_DIR}" && pwd)
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source_dir=android/app/src/main/kotlin/ls/bloomee/musicplayer/haptics
sources=(HapticModels MiHapticPatternBuilder HapticEcgSampler RustHapticScore
         HapticTelemetry SmartMusicHapticsEngine BeatPulseShaper MelodyContourAccumulator)
paths=()
for source in "${sources[@]}"; do paths+=("$source_dir/$source.kt"); done
kotlinc "${paths[@]}" tools/haptics/*.kt -include-runtime -d "$clips/haptics-compare.jar"
java -jar "$clips/haptics-compare.jar"
cargo test --locked --manifest-path rust/Cargo.toml --lib haptics
HAPTIC_CLIPS_DIR="$clips" cargo test --locked --manifest-path rust/Cargo.toml --lib \
  haptics_export_comparison_scores -- --ignored
java -jar "$clips/haptics-compare.jar" "$clips" | tee "$clips/summary.txt"
