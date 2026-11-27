#!/usr/bin/env bash
# Audit collaborator access across owned repositories.
# Requires AUDIT_GITHUB_TOKEN (classic PAT with repo scope) or GITHUB_TOKEN.
set -euo pipefail

OWNER="${OWNER:-sasha-russia}"
ALLOWED="${ALLOWED_LOGINS:-sasha-russia}"
TOKEN="${AUDIT_GITHUB_TOKEN:-${GITHUB_TOKEN:-}}"

if [[ -z "$TOKEN" ]]; then
  echo "AUDIT_GITHUB_TOKEN or GITHUB_TOKEN is required" >&2
  exit 2
fi

auth=(-H "Authorization: Bearer ${TOKEN}" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")

mapfile -t repos < <(
  curl -sS "${auth[@]}" \
    "https://api.github.com/user/repos?affiliation=owner&per_page=100" \
    | OWNER="$OWNER" python3 -c '
import json, os, sys
owner = os.environ["OWNER"]
repos = json.load(sys.stdin)
print("\n".join(r["name"] for r in repos if r.get("owner", {}).get("login") == owner))
'
)

if [[ ${#repos[@]} -eq 0 ]]; then
  echo "No owned repositories returned for ${OWNER}" >&2
  exit 1
fi

echo "Auditing ${#repos[@]} repos owned by ${OWNER}"
echo "Allowed logins: ${ALLOWED}"
echo

failures=0
export ALLOWED
for repo in "${repos[@]}"; do
  code=$(curl -sS -o /tmp/collabs.json -w "%{http_code}" "${auth[@]}" \
    "https://api.github.com/repos/${OWNER}/${repo}/collaborators?affiliation=all&per_page=100")
  if [[ "$code" != "200" ]]; then
    echo "FAIL  ${OWNER}/${repo}: HTTP ${code}"
    failures=$((failures + 1))
    continue
  fi

  outsiders=$(ALLOWED="$ALLOWED" python3 - <<'PY'
import json, os
allowed = {x.strip() for x in os.environ["ALLOWED"].split(",") if x.strip()}
data = json.load(open("/tmp/collabs.json"))
print("\n".join(f"{u['login']}:{u.get('role_name', '?')}" for u in data if u.get("login") not in allowed))
PY
)

  if [[ -n "$outsiders" ]]; then
    echo "FAIL  ${OWNER}/${repo}: outsiders →"
    printf '%s\n' "$outsiders" | sed 's/^/        /'
    failures=$((failures + 1))
  else
    echo "OK    ${OWNER}/${repo}"
  fi
done

echo
if [[ "$failures" -gt 0 ]]; then
  echo "Access audit failed: ${failures} finding(s)"
  exit 1
fi
echo "Access audit clean"
