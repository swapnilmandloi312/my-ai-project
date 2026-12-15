#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
javac -d "$tmp" app/src/main/java/com/swapnilailabs/freefall/Command.java tests/CommandTest.java
java -cp "$tmp" com.swapnilailabs.freefall.CommandTest
