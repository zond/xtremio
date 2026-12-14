#!/bin/bash
cd /tmp/claude-1000/s/532792323520/scratchpad/screen
while read m; do
  t=$(echo $m | tr '/.' '__')
  (RUNS=1 timeout 2400 python3 -I screen_harness.py recommend_bench.py rec_$t openrouter:$m > rec_$t.log 2>&1; echo EXIT=$? >> rec_$t.log) &
  (timeout 1800 python3 -I screen_harness.py vibe_sort.py vibe_$t openrouter:$m > vibe_$t.log 2>&1; echo EXIT=$? >> vibe_$t.log) &
done < models.txt
wait
echo ALLDONE
