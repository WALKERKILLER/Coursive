#!/usr/bin/env bash
# Print the app test files of one shard, relative to app/.
# usage: list-app-tests.sh SHARD TOTAL   (SHARD counts from 1)
# Files are dealt out from largest to smallest, so shards stay close in size.
set -euo pipefail
shard=$1 total=$2
cd "$(dirname "$0")/../app"
find test -name '*_test.dart' -printf '%s %p\n' | LC_ALL=C sort -k1,1nr -k2,2 |
  awk -v s="$shard" -v n="$total" '(NR - 1) % n == s - 1 { print $2 }'
