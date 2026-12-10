# Prints FILENAME when the file declares tests and Linux's Debug build
# compiles none of them: each sits in an `#if`, `#elseif` or `#else` branch
# that build does not take. A condition is evaluated as that build would,
# from what this knows of it: `canImport` of a module named below, `os`,
# `arch` of the machine named by `-v arch=` (as `uname -m` gives it),
# `targetEnvironment`, `DEBUG`, `true` and `false`, combined with `!`,
# `&&`, `||` and parentheses. Anything else, such as `compiler(>=7)`, a
# module named nowhere here, or another flag, it cannot answer for that
# build, so it names it and exits 2, as it does without a machine: a scan
# that guessed could pass a file Linux never compiles.

BEGIN {
  split("Darwin AppKit UIKit ImageIO UniformTypeIdentifiers CoreGraphics CoreText CoreImage " \
        "AVFoundation CryptoKit Compression ObjectiveC QuartzCore WebKit SwiftUI Vision " \
        "NaturalLanguage PDFKit AudioToolbox CoreMedia CoreVideo Metal FoundationModels " \
        "Security CoreServices SwiftData Musl Android WinSDK ucrt", names, " ")
  for (i in names) absent[names[i]] = 1
  split("Foundation FoundationEssentials FoundationNetworking FoundationXML Glibc Dispatch " \
        "Testing XCTest Crypto GRDB", names, " ")
  for (i in names) present[names[i]] = 1
  split("macOS iOS tvOS watchOS visionOS Windows Android FreeBSD OpenBSD WASI", names, " ")
  for (i in names) otherSystem[names[i]] = 1
  if (arch == "") { print "apple-only-test-files.awk: no -v arch=" > "/dev/stderr"; failed = 1; exit 2 }
  if (arch == "aarch64") arch = "arm64"
}

# Splits a condition into tokens: `!`, `&&`, `||`, `(`, `)`, and atoms, an
# atom being a name with any argument list it has.
function tokenize(text,    n, c, start, depth) {
  n = 0; count = 0
  while (n < length(text)) {
    n++; c = substr(text, n, 1)
    if (c ~ /[ \t]/) continue
    if (c == "!" || c == "(" || c == ")") { tok[++count] = c; continue }
    if (c == "&" || c == "|") { tok[++count] = c c; n++; continue }
    start = n
    while (n < length(text) && substr(text, n + 1, 1) ~ /[A-Za-z0-9_]/) n++
    if (substr(text, n + 1, 1) == "(") {
      depth = 0
      do {
        n++; c = substr(text, n, 1)
        if (c == "(") depth++
        if (c == ")") depth--
      } while (depth > 0 && n < length(text))
    }
    tok[++count] = substr(text, start, n - start + 1)
  }
  tok[count + 1] = ""
}

function atom(t,    name, argument) {
  name = t; argument = ""
  if (index(t, "(")) {
    name = substr(t, 1, index(t, "(") - 1)
    argument = substr(t, index(t, "(") + 1); sub(/\)$/, "", argument); gsub(/[ \t]/, "", argument)
  }
  if (name == "canImport") {
    sub(/\..*/, "", argument)
    if (argument in present) return 1
    if (argument in absent) return 0
  }
  if (name == "os" && argument == "Linux") return 1
  if (name == "os" && argument in otherSystem) return 0
  if (name == "arch") return argument == arch
  if (name == "targetEnvironment" || t == "false") return 0
  if (t == "true" || t == "DEBUG") return 1
  unknown = unknown (unknown == "" ? "" : ", ") t
  return 0
}

function primary(    value) {
  if (tok[pos] == "!") { pos++; return !primary() }
  if (tok[pos] == "(") { pos++; value = either(); pos++; return value }
  return atom(tok[pos++])
}

function both(    value, next_) {
  value = primary()
  while (tok[pos] == "&&") { pos++; next_ = primary(); value = value && next_ }
  return value
}

function either(    value, next_) {
  value = both()
  while (tok[pos] == "||") { pos++; next_ = both(); value = value || next_ }
  return value
}

function holds(text,    value) {
  sub(/\/\/.*/, "", text)
  tokenize(text); pos = 1; unknown = ""
  value = either()
  if (unknown != "") {
    print FILENAME ":" FNR ": cannot say whether Linux's Debug build takes " unknown > "/dev/stderr"
    failed = 1
  }
  return value
}

function compiled(    i) {
  for (i = 1; i <= depth; i++) if (!active[i]) return 0
  return 1
}

function report() {
  if (prev != "" && tests > 0 && tests == hidden) print prev
}

FNR == 1 { report(); prev = FILENAME; tests = 0; hidden = 0; depth = 0 }
/^[ \t]*#if[ \t]/ {
  condition = $0; sub(/^[ \t]*#if[ \t]+/, "", condition)
  depth++; active[depth] = holds(condition); taken[depth] = active[depth]; next
}
/^[ \t]*#elseif[ \t]/ {
  condition = $0; sub(/^[ \t]*#elseif[ \t]+/, "", condition)
  value = holds(condition)
  active[depth] = !taken[depth] && value; taken[depth] = taken[depth] || value; next
}
/^[ \t]*#else/ { active[depth] = !taken[depth]; taken[depth] = 1; next }
/^[ \t]*#endif/ { depth--; next }
# A test: `@Test`, after any other attributes on its line, or an XCTest
# method.
/^[ \t]*(@[A-Za-z_][A-Za-z0-9_]*(\([^)]*\))?[ \t]+)*@Test([ \t(]|$)|^[ \t]*func test[A-Z_]/ {
  tests++; if (!compiled()) hidden++
}
END { if (failed) exit 2; report() }
