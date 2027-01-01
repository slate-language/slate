#!/bin/zsh
#
# slate as a sysl package, proven end to end: `examples/package` copied out of the repository, built
# against this tree as a path dependency, run, and its output compared. The sysl programs printed in
# `docs/library/embedding.md` are then put through the same.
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

# The programs on the embedding page, each built and run as it is printed there. A page nobody runs
# goes on showing a name the package no longer has.
mkdir page
awk '
    /^```sysl$/ { n += 1; inside = 1; next }
    /^```$/     { inside = 0; next }
    inside      { print > ("page/" n ".sysl") }
' "$root/docs/library/embedding.md"

cat > page/1.txt <<'EOF'
hello, slate
hello, sysl
error: `nobody` is not defined
 --> broken.sl:1:7
  |
1 | print(nobody)
  |       ^^^^^^
EOF

cat > page/2.txt <<'EOF'
{of: "tea", sum: 4.5}
4.5
<function> 15
EOF

cat > page/3.txt <<'EOF'
script: 12
script: there is no `wheel`
script: argument 1 should be a number, and is text
EOF

# The next two draw a report over several lines, and the page quotes only how it begins.
cat > page/4.txt <<'EOF'
ran
failed:
took too many steps
ran
EOF

cat > page/5.txt <<'EOF'
error: this program was cancelled by its host
EOF

cat > page/6.txt <<'EOF'
script: 42
lost.sl:1: lost.sl has nothing called ./lost.sl
EOF

programs=(page/*.sysl(N))

if [ ${#programs} -ne 6 ]; then
    echo "package-check: the embedding page has ${#programs} sysl programs, and this script knows what 6 print" >&2
    exit 1
fi

libuv=$(grep -E '^ *libuv \{ git = ' "$root/sysl.hocon")

for n in 1 2 3 4 5 6; do
    mkdir "page/$n"
    cp "page/$n.sysl" "page/$n/main.sysl"

    # The page says its fifth program depends on libuv as well.
    if [ $n -eq 5 ]; then
        awk -v line="$libuv" '{ print } /^dependencies \{/ { print line }' sysl.hocon > "page/$n/sysl.hocon"
    else
        cp sysl.hocon "page/$n/sysl.hocon"
    fi

    ( cd "page/$n" && sysl build -O0 . -o "$work/page/$n/program" )
    "page/$n/program" > "page/$n/out.txt"

    case $n in
        4) grep -oE '^(ran$|failed:|took too many steps$)' "page/$n/out.txt" > "page/$n/seen.txt" || true ;;
        5) head -1 "page/$n/out.txt" > "page/$n/seen.txt" ;;
        # A report ends its own last line, so printing one leaves a blank line that the page does not show.
        *) grep -v '^$' "page/$n/out.txt" > "page/$n/seen.txt" ;;
    esac

    if ! diff "page/$n/seen.txt" "page/$n.txt"; then
        echo "package-check: program $n on the embedding page printed something else (see $work/page/$n/out.txt)" >&2
        exit 1
    fi

    echo "package-check: program $n on the embedding page ran"
done

echo "package-check: OK"
rm -rf "$work"
