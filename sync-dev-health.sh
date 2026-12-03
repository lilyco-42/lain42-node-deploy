#!/usr/bin/env bash
set -euo pipefail

main_host=${LAIN42_SSH:-lain42-ip}
dev_host=${LAIN42_DEV_SSH:-lain42-dev}
snapshot=$(mktemp)
trap 'rm -f "$snapshot"' EXIT

ssh -o BatchMode=yes "$main_host" 'python3 -' > "$snapshot" <<'PY'
import json
import time
from pathlib import Path

base = Path('/opt/studio-billing')
nodes = json.loads((base / 'proxy-extras.json').read_text())
audit = json.loads((base / 'proxy-health-approved.json').read_text())
checked = int(audit['checked_epoch'])
if not 0 <= time.time() - checked <= 90 * 60:
    raise SystemExit('主站 HTTPS 审核快照已过期')

states = {'APPROVED': 'approved', 'HTTPS_FAIL': 'https_failed', 'SLOW': 'slow'}
regions = {
    '🇺🇸': '美国', '🇩🇪': '德国', '🇦🇺': '澳大利亚', '🇰🇷': '韩国',
    '🇵🇭': '菲律宾', '🇭🇰': '香港', '🇯🇵': '日本', '🇸🇬': '新加坡',
}
protocols = {'vless', 'vmess', 'hysteria2', 'tuic', 'anytls', 'ss', 'trojan'}
configured = {node['name']: node.get('type') for node in nodes}
approved = set(audit['approved_names'])
rows = []
for result in audit['results']:
    name = result['name']
    protocol = configured.get(name)
    state = states.get(result.get('status'))
    if protocol not in protocols or state is None or (state == 'approved' and name not in approved):
        continue
    region = next((label for prefix, label in regions.items() if name.startswith(prefix)), '其他')
    if region == '美国' and '洛杉矶' in name:
        region = '美国 · 洛杉矶'
    elapsed = result.get('elapsed_ms')
    rows.append({'region': region, 'protocol': protocol, 'state': state,
                 'elapsed_ms': elapsed if isinstance(elapsed, int) and 0 <= elapsed <= 60000 else None})

if not rows:
    raise SystemExit('主站审核快照暂无可同步记录')
print(json.dumps({'checked_unix': checked, 'rows': rows}, ensure_ascii=False))
PY

ssh -o BatchMode=yes "$dev_host" 'set -eu
dir=/var/lib/lain42-portal
umask 077
staged=$(mktemp "$dir/.official-proxy-audit.XXXXXXXX")
trap '\''rm -f "$staged"'\'' EXIT
cat > "$staged"
mv -f "$staged" "$dir/official-proxy-audit.json"' < "$snapshot"
echo '已同步主站 HTTPS 审核至 dev（仅地区、协议、审核状态和耗时）'
