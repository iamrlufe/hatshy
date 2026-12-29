#!/bin/bash
# Замер Т9 без симулятора: собирает WordIndex и Suggester вместе с Tools/t9_eval/main.swift и гоняет их по словарю.
# Использование: Tools/t9_eval.sh [папка с Shared (по умолчанию Shared)] [words.bin] [seed]
# «До»: git archive origin/main Shared | tar -x -C /tmp/before && Tools/t9_eval.sh /tmp/before/Shared
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
shared="${1:-$root/Shared}"
words="${2:-$root/Keyboard/words.bin}"
out="$(mktemp -d)"
swiftc -O -swift-version 5 -o "$out/t9_eval" "$shared/WordIndex.swift" "$shared/Suggester.swift" "$root/Tools/t9_eval/main.swift"
"$out/t9_eval" "$words" "${3:-1}"
