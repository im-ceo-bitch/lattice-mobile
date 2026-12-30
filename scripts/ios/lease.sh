#!/bin/bash
# Compare-and-swap protects the same release window in Actions and on the Mac.
set -euo pipefail
ref=refs/tags/lattice-testflight-publisher
case "$1" in
  acquire)
    owner=$(git -c user.name=Lattice -c user.email=release@localhost commit-tree 'HEAD^{tree}' -p HEAD -m "TestFlight lease $(uuidgen)")
    git push --force-with-lease="$ref:" origin "$owner:$ref" >&2
    printf '%s\n' "$owner"
    ;;
  release)
    git push --force-with-lease="$ref:$2" origin ":$ref" >&2
    ;;
  *) exit 2 ;;
esac
