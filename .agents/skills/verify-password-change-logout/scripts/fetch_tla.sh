#!/usr/bin/env bash
# Downloads the pinned TLA+ tools jar into tools/tla/ (gitignored) and checks its hash.
set -euo pipefail
VERSION="v1.8.0"
SHA256="b6cd3c359d6b9f5ee8af6699fb8e0e87606cbbff644954fbe79fd8f4b68da6f7"
ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
DIR="$ROOT/tools/tla"
JAR="$DIR/tla2tools-$VERSION.jar"
mkdir -p "$DIR"
if [ ! -f "$JAR" ]; then
  echo "Fetching tla2tools.jar $VERSION ..." >&2
  curl -fsSL -o "$JAR.part" "https://github.com/tlaplus/tlaplus/releases/download/$VERSION/tla2tools.jar"
  mv "$JAR.part" "$JAR"
fi
echo "$SHA256  $JAR" | sha256sum -c --quiet - || { echo "checksum mismatch for $JAR; delete it and rerun" >&2; exit 2; }
echo "$JAR"
