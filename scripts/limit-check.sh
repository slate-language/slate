#!/bin/zsh
#
# The built `slate` makes room for more open files than its shell gave it: started with room for 256, a
# program opens 600 listeners.
#
#     scripts/limit-check.sh [<slate>]        `./slate` unless another is named
#
# The suite cannot see this. The limit is raised in `bin/slate.sysl`, which is the program and not the
# module, and it is the whole process's, so a test that raised it would raise it for every other test.
#
# **Only the soft limit is lowered** (`-S`): a plain `ulimit -n` lowers the hard one with it, and nothing
# may be raised past that.

set -e

root=$(cd "$(dirname "$0")/.." && pwd)
slate="${1:-$root/slate}"
work=$(mktemp -d "${TMPDIR:-/tmp}/slate-limit-XXXXXX")

trap 'rm -rf "$work"' EXIT

cat > "$work/many.sl" <<'EOF'
import { listen, close } from slate:net

val held = []

for i in 0..<600 do held.push(listen(0, c -> null))
for s in held do close(s)

print(held.length)
EOF

ulimit -Sn 256

said=$("$slate" "$work/many.sl" 2>&1) || true

if [[ "$said" != "600" ]]; then
    echo "limit-check: 600 listeners under a soft limit of 256 answered: $said" >&2
    exit 1
fi

echo "limit-check: OK"
