"""Print only OpenRouter key usage and limit numbers. Never prints the key."""
import json, sys, urllib.request
sys.path.insert(0, "/home/zond/projects/strem/xtremio/tool/recommendations")
import bench_env

import os
key = bench_env.key("openrouter")
if not key and os.environ.get("O_KEY", "").startswith("sk-or-"):
    key = os.environ["O_KEY"]  # the owner's .env has it on the O_KEY line
req = urllib.request.Request("https://openrouter.ai/api/v1/key",
                             headers={"Authorization": f"Bearer {key}"})
try:
    with urllib.request.urlopen(req, timeout=30) as r:
        d = json.load(r).get("data", {})
except Exception as e:
    sys.exit("key endpoint failed: " + bench_env.describe(e))
for f in ("usage", "usage_daily", "limit", "limit_remaining", "is_free_tier"):
    if f in d:
        print(f"{f}: {d[f]}")
