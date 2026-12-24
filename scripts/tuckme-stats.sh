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
echo "── Website (tuckme.joewilson.ai · Vercel Web Analytics) ──"
echo "  Dashboard: https://vercel.com/obeyllc/tuckme/analytics"
echo "  Events tracked: pageviews, download_dmg, click_github, click_ai_cookbook, click_agents_md, copy_ai_prompt, copy_build_cmd, switch_tint"
echo ""
