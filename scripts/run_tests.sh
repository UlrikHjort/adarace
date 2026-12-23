#!/bin/bash
# AdaRace: a driving simulator in Ada
# Copyright (c) 2026 Ulrik Hørlyk Hjort
# SPDX-License-Identifier: MIT
#
# The headless tests, several copies at once, each taking the next check left.  Half the
# processors, so that the machine stays usable; JOBS=1 does it all in one.

cd "$(dirname "$0")/.." || exit 1
JOBS=${JOBS:-$(( ($(nproc) + 1) / 2 ))}
OUT=obj/test/parts
CLAIMS=obj/test/claims
mkdir -p "$OUT" "$CLAIMS"
rm -f "$OUT"/*.log
find "$CLAIMS" -mindepth 1 -maxdepth 1 -type d -empty -delete

if [ "$JOBS" -le 1 ]; then
    exec ./bin/simtest
fi

# How long a road takes to build is measured alone, before the rest
if ! ADARACE_ONLY=load ./bin/simtest > "$OUT/load.log" 2>&1; then
    cat "$OUT/load.log"
    exit 1
fi
cat "$OUT/load.log"

pids=()
for k in $(seq "$JOBS"); do
    ADARACE_PART=$k/$JOBS ./bin/simtest > "$OUT/$k.log" 2>&1 &
    pids+=($!)
done

bad=0
for k in $(seq "$JOBS"); do
    wait "${pids[$((k - 1))]}"
    code=$?
    cat "$OUT/$k.log"
    # (a part that stopped half way has no last line)
    if [ "$code" -ne 0 ] || ! grep -q '^All passed$' "$OUT/$k.log"; then
        bad=$((bad + 1))
        echo "PART $k of $JOBS FAILED (exit $code): $OUT/$k.log"
    fi
done

echo
echo "$(cat "$OUT"/*.log | grep -c '^  ok ') checks ok, $(cat "$OUT"/*.log | grep -c '^  FAIL ') failed, in $JOBS parts"
grep -h '^  FAIL ' "$OUT"/*.log
# Every check must have been claimed by someone
units=$(sed -n 's/^units *//p' "$OUT/1.log")
claimed=$(find "$CLAIMS" -mindepth 1 -maxdepth 1 -type d | wc -l)
if [ "$units" != "$claimed" ]; then
    echo "ONLY $claimed of ${units:-?} groups of checks were run"
    bad=$((bad + 1))
fi
[ "$bad" -eq 0 ]
