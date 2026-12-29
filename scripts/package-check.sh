#!/bin/zsh
#
# slate as a sysl package, proven end to end: `examples/package` copied out of the repository, built
# against this tree as a path dependency, run, and its output compared.
#
#     scripts/package-check.sh
#
# What the suite cannot see is that a package may depend on slate at all: sysl refuses a dependency
# holding a file that begins a program, and only a consumer's build reads slate as one. It is a full
# compile of the tree, so it is a release and CI step rather than part of `sysl test .`.
#
# **The copy is what makes it a consumer**: it stands outside the repository, as any project depending
# on slate does, and what the build writes beside its manifest is thrown away with it.

set -e

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/slate-package-XXXXXX")

cp "$root"/examples/package/main.sysl "$work/"
sed "s|path = \"../..\"|path = \"$root\"|" "$root/examples/package/sysl.hocon" > "$work/sysl.hocon"

if ! grep -qF "path = \"$root\"" "$work/sysl.hocon"; then
    echo "package-check: examples/package/sysl.hocon no longer names slate as path = \"../..\"" >&2
    exit 1
fi

cd "$work"
sysl build . -o "$work/host"

version=$(sed -n 's/^ *version *= *"\(.*\)".*/\1/p' "$root/sysl.hocon" | head -1)

cat > expected.txt <<EOF
slate $version
[slate] [1, 4, 9]
sizes: [{name: "door", area: 9}]
area of the first: 9
files.sl: refused
forever.sl: stopped by the step limit
after.sl: ran
EOF

./host > out.txt

# The refused program's report is drawn over several lines; what is held here is that it arrived, and
# named the file it is about.
if ! diff <(grep -E '^(slate |\[slate\]|sizes: |area |[a-z]+\.sl: )' out.txt) expected.txt; then
    echo "package-check: the program printed something else (see $work/out.txt)" >&2
    exit 1
fi

if ! grep -q '^\[refused\]' out.txt || ! grep -q -- '--> broken.sl' out.txt; then
    echo "package-check: the refused program's report did not arrive naming broken.sl (see $work/out.txt)" >&2
    exit 1
fi

echo "package-check: OK"
rm -rf "$work"
