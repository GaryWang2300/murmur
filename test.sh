#!/bin/zsh
# Builds Murmur and runs its self-tests side by side. The model tests run one after the other.
cd "${0:A:h}" || exit 1
source ./sdk.sh
swift build -c release 2>&1 | grep -E 'error:|Build complete' ; [[ ${pipestatus[1]} == 0 ]] || exit 1
bin=.build/release/Murmur
out=$(mktemp -d)
pids=()
for g in settings keys text clipboard; do $bin --self-test $g > $out/$g 2>&1 & pids+=($!); done
{ $bin --self-test speech > $out/speech 2>&1; a=$?; $bin --self-test ai > $out/ai 2>&1 && exit $a; } & pids+=($!)
bad=0
for p in $pids; do wait $p || bad=1; done
cat $out/*; rm -r $out
[[ $bad == 0 ]] && echo "ALL PASSED" || { echo "SOME FAILED"; exit 1 }
