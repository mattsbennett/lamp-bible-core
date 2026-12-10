#!/bin/bash
# Holds apple-only-test-files.awk to cases whose answer is known: each file
# is flagged or not as Linux's Debug build would compile its tests.
# check.sh runs this before it trusts the scan; it exits 1 on a wrong answer.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cases=$(mktemp -d)
trap 'rm -rf "$cases"' EXIT
w() { printf '%b' "$2" > "$cases/$1.swift"; }
# Flagged: no test compiles on Linux.
w darwin-not-debug '#if canImport(Darwin) && !DEBUG\n@Test func a() {}\n#endif\n'
w else-of-linux '#if !canImport(Darwin)\nlet x = 1\n#else\n@Test func a() {}\n#endif\n'
w nested '#if DEBUG\n#if canImport(AppKit)\n@Test func a() {}\n#endif\n#endif\n'
w xctest-darwin '#if canImport(Darwin)\nfunc testA() {}\n#endif\n'
w comment '#if canImport(Darwin) // apple only\n@Test func a() {}\n#endif\n'
w other-machine '#if os(macOS) || arch(arm64)\n@Test func a() {}\n#endif\n'
w after-attributes '#if canImport(Darwin)\n@MainActor @Test func a() {}\n#endif\n'
# Not flagged: some test compiles on Linux.
w both-platforms '#if os(macOS) || os(Linux)\n@Test func a() {}\n#endif\n'
w else-of-darwin '#if canImport(Darwin)\n@Test func a() {}\n#else\n@Test func b() {}\n#endif\n'
w elseif-linux '#if os(macOS)\n@Test func a() {}\n#elseif os(Linux)\n@Test func b() {}\n#endif\n'
w parens '#if !(canImport(Darwin) || os(iOS))\n@Test func a() {}\n#endif\n'
w import-guard-only '#if canImport(Darwin)\nimport Darwin\n#endif\n@Test func a() {}\n'
w this-machine '#if os(macOS) || arch(x86_64)\n@Test func a() {}\n#endif\n'
# As on an x86_64 runner, which northtail is.
expected=$'after-attributes\ncomment\ndarwin-not-debug\nelse-of-linux\nnested\nother-machine\nxctest-darwin'
found=$(cd "$cases" && awk -v arch=x86_64 -f "$here/apple-only-test-files.awk" *.swift | sed 's/\.swift$//' | sort)
if [ "$found" != "$expected" ]; then
  echo "apple-only-test-files.awk flagged:"; echo "$found" | sed 's/^/  /'
  echo "where it should flag:"; echo "$expected" | sed 's/^/  /'
  exit 1
fi
# What it cannot answer for that build it refuses, rather than guess.
for condition in 'compiler(>=7.0)' 'canImport(SomethingNew)' 'SOME_FLAG' 'os(Haiku)'; do
  printf '#if %s\n@Test func a() {}\n#endif\n' "$condition" > "$cases/unknown.swift"
  if awk -v arch=x86_64 -f "$here/apple-only-test-files.awk" "$cases/unknown.swift" > /dev/null 2>&1; then
    echo "apple-only-test-files.awk answered for #if $condition, which it cannot know"
    exit 1
  fi
done
