#!/bin/bash
set -euo pipefail

# Live traffic & download scoreboard for Tuck Me (GitHub + DMG Releases + Vercel Web Analytics)
REPO="joewilsonai/tuck-me"

echo "╔══════════════════════════════════════════════════════════════╗"
echo "║           TUCK ME — LIVE TRAFFIC & DOWNLOADS                ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""

echo "── GitHub Repository (github.com/$REPO) ──"
gh api "repos/$REPO" --jq '"  Stars: \(.stargazers_count)  ·  Forks: \(.forks_count)  ·  Open Issues: \(.open_issues_count)"'

echo ""
echo "── GitHub 14-Day Traffic ──"
VIEWS=$(gh api "repos/$REPO/traffic/views")
CLONES=$(gh api "repos/$REPO/traffic/clones")
python3 - "$VIEWS" "$CLONES" << 'PY'
import json, sys
v = json.loads(sys.argv[1])
c = json.loads(sys.argv[2])
print(f"  Views:  {v.get('count',0):>5} total  ({v.get('uniques',0)} unique visitors)")
print(f"  Clones: {c.get('count',0):>5} total  ({c.get('uniques',0)} unique cloners)")
PY

echo ""
echo "── Top GitHub Referrers (14d) ──"
REFS=$(gh api "repos/$REPO/traffic/popular/referrers")
python3 - "$REFS" << 'PY'
import json, sys
refs = json.loads(sys.argv[1])
if not refs:
    print("  (no referrers recorded yet — updates hourly on GitHub)")
for r in refs[:8]:
    print(f"  {r['referrer']:28} {r['count']:>4} views  ({r['uniques']} unique)")
PY

echo ""
echo "── Direct DMG Downloads (GitHub Releases) ──"
RELS=$(gh api "repos/$REPO/releases")
python3 - "$RELS" << 'PY'
import json, sys
rels = json.loads(sys.argv[1])
total = 0
for rel in rels:
    for a in rel.get("assets", []):
        cnt = a.get("download_count", 0)
        total += cnt
        print(f"  {rel['tag_name']:8} {a['name']:30} {cnt:>5} downloads")
print(f"  Total DMG downloads: {total}")
PY

echo ""
echo "── Website (tuckme.joewilson.ai · Cookie-Free PostHog, 14d) ──"
python3 - << 'PY'
import json, subprocess, urllib.request
try:
    def secret(name):
        return subprocess.check_output(["/Users/joewilson/CodingProjects/gemos/bin/gem-secret", name], text=True).strip()
    host = secret("POSTHOG_HOST").rstrip("/")
    proj = secret("POSTHOG_PROJECT_ID")
    pat = secret("POSTHOG_PERSONAL_API_KEY")
    q = {
        "query": {
            "kind": "HogQLQuery",
            "query": """
                SELECT event, count() AS total, count(DISTINCT person_id) AS uniques
                FROM events
                WHERE timestamp >= now() - INTERVAL 14 DAY
                  AND (properties.$host = 'tuckme.joewilson.ai' OR properties.app = 'tuck-me')
                GROUP BY event
                ORDER BY total DESC
            """
        }
    }
    req = urllib.request.Request(
        f"{host}/api/projects/{proj}/query/",
        data=json.dumps(q).encode(),
        headers={"Authorization": f"Bearer {pat}", "Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=15) as r:
        rows = json.loads(r.read()).get("results", [])
    if not rows:
        print("  (no website events recorded yet)")
    else:
        for ev, total, uniq in rows:
            print(f"  {ev:28} {total:>5} total  ({uniq} unique)")
    print(f"  Dashboard: {host}/project/{proj}/activity/explore")
except Exception as e:
    print(f"  PostHog query skipped: {e}")
PY
echo ""
