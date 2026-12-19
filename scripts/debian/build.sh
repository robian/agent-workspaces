#!/usr/bin/env bash
# Build the ARM64 disk on any Docker Buildx host with ARM64 support.
set -euo pipefail

case "${1:-}" in
  -h|--help)
    echo "Usage: $0 [OUTPUT.raw]  (default: .local/debian-arm64.raw)"
    exit 0 ;;
esac
if (( $# > 1 )); then echo "Unexpected arguments. See --help." >&2; exit 1; fi

output=${1:-.local/debian-arm64.raw}
if [[ -e "$output" || -L "$output" ]]; then
  echo "Output already exists: $output. Choose another filename." >&2
  exit 1
fi
root=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$(dirname "$output")"
work=$(mktemp -d "$(dirname "$output")/.debian-build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
docker buildx build --platform linux/arm64 \
  --file "$root/images/debian/Dockerfile" \
  --output "type=local,dest=$work" "$root"
tar -xSf "$work/debian.tar" -C "$work" debian.raw
ln "$work/debian.raw" "$output"
echo "Stopped Debian ARM64 disk ready: $output"
