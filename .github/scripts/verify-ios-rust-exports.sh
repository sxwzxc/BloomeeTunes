#!/usr/bin/env bash
set -euo pipefail

runner=${1:?Pass the path to the iOS app executable}
exports=$(xcrun dyld_info -exports "$runner")

for symbol in frb_get_rust_content_hash frb_init_frb_dart_api_dl \
  frb_create_shutdown_callback frb_pde_ffi_dispatcher_primary \
  frb_pde_ffi_dispatcher_sync store_dart_post_cobject; do
  if ! grep -Eq "[[:space:]]_${symbol}([[:space:]]|$)" <<< "$exports"; then
    printf 'Missing Rust bridge export in %s: _%s\n' "$runner" "$symbol" >&2
    exit 1
  fi
done
