#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v wasm-ld > /dev/null; then
  if command -v rustc > /dev/null; then
    HOST="$(rustc -vV | sed -n 's/^host: //p')"
    PATH="$(rustc --print sysroot)/lib/rustlib/$HOST/bin/gcc-ld:$PATH"
  fi
fi
if ! command -v wasm-ld > /dev/null; then
  echo "wasm-ld not found. Install LLVM's lld or a Rust toolchain." >&2
  exit 1
fi

mkdir -p build
blood pkg fetch
blood build blood_safari_extension.safari_capi.c_api --target wasm32-unknown-unknown \
  --emit cdylib -o build/SafariScripts.wasm
