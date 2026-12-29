#!/usr/bin/env bash
# Verify a migrated project site: repo config, GitHub Pages settings, DNS,
# HTTPS, latest main workflow run, and hub redirect.
#
# Usage: ./scripts/verify-site.sh <repo> <subdomain>
# Example: ./scripts/verify-site.sh keystone keystone.tacoda.dev

set -uo pipefail

REPO="${1:-}"
DOMAIN="${2:-}"
if [[ -z "$REPO" || -z "$DOMAIN" ]]; then
  echo "usage: $0 <repo> <subdomain>" >&2
  exit 2
fi

OWNER="${GITHUB_OWNER:-tacoda}"
FAIL=0
ok()   { printf 'ok   - %s\n' "$*"; }
bad()  { printf 'FAIL - %s\n' "$*"; FAIL=1; }
warn() { printf 'warn - %s\n' "$*"; }

b64d() { python3 -c 'import base64,sys; print(base64.b64decode(sys.stdin.read()).decode(), end="")'; }
trim() { tr -d '\r\n' <<<"$1" | sed 's/^ *//; s/ *$//'; }

# 1. static/CNAME
cname_file=$(gh api "repos/$OWNER/$REPO/contents/static/CNAME" --jq '.content' 2>/dev/null | b64d 2>/dev/null | tr -d '\r\n' || true)
if [[ "$(trim "$cname_file")" == "$DOMAIN" ]]; then
  ok "static/CNAME = $DOMAIN"
else
  bad "static/CNAME is '$(trim "$cname_file")' (want $DOMAIN)"
fi

# 2. go.mod imports the shared theme
gomod=$(gh api "repos/$OWNER/$REPO/contents/go.mod" --jq '.content' 2>/dev/null | b64d 2>/dev/null || true)
if grep -q 'github.com/tacoda/tacoda-hugo-theme' <<<"$gomod"; then
  ok "go.mod imports the shared theme module"
else
  bad "go.mod does not reference github.com/tacoda/tacoda-hugo-theme"
fi

# 3. workflow calls the reusable Hugo Pages workflow
wf=$(gh api "repos/$OWNER/$REPO/contents/.github/workflows/pages.yml" --jq '.content' 2>/dev/null | b64d 2>/dev/null || true)
if grep -q 'tacoda/.github/.github/workflows/hugo-pages.yml' <<<"$wf"; then
  ok ".github/workflows/pages.yml calls the reusable workflow"
else
  bad ".github/workflows/pages.yml missing or not calling tacoda/.github/.github/workflows/hugo-pages.yml"
fi

# 4. GitHub Pages settings
pages=$(gh api "repos/$OWNER/$REPO/pages" 2>/dev/null || true)
if [[ -z "$pages" ]]; then
  bad "GitHub Pages is not configured for $OWNER/$REPO"
else
  build_type=$(gh api "repos/$OWNER/$REPO/pages" --jq '.build_type // ""' 2>/dev/null || true)
  cname=$(gh api "repos/$OWNER/$REPO/pages" --jq '.cname // ""' 2>/dev/null || true)
  https=$(gh api "repos/$OWNER/$REPO/pages" --jq '.https_enforced // false' 2>/dev/null || true)
  cert=$(gh api "repos/$OWNER/$REPO/pages" --jq '.https_certificate.state // ""' 2>/dev/null || true)
  [[ "$build_type" == "workflow" ]] && ok "Pages source is GitHub Actions" || bad "Pages build_type='$build_type' (want workflow)"
  [[ "$cname" == "$DOMAIN" ]] && ok "Pages custom domain = $DOMAIN" || bad "Pages custom domain='$cname' (want $DOMAIN)"
  [[ "$https" == "true" ]] && ok "Enforce HTTPS is on" || bad "Enforce HTTPS is off"
  [[ "$cert" == "approved" ]] && ok "TLS certificate approved" || bad "TLS certificate state='$cert' (want approved)"
fi

# 5. DNS
dns=$(dig +short "$DOMAIN" 2>/dev/null | tr '\n' ' ' | sed 's/ *$//')
if [[ -z "${dns// /}" ]]; then
  bad "DNS: $DOMAIN does not resolve"
else
  ok "DNS resolves: $dns"
  if grep -qE '185\.199\.(108|109|110|111)\.153|tacoda\.github\.io' <<<"$dns"; then
    ok "DNS points at GitHub Pages"
  else
    bad "DNS does not point at GitHub Pages"
  fi
fi

# 6. HTTPS homepage
code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 20 "https://$DOMAIN/" 2>/dev/null || true)
if [[ "$code" == "200" ]]; then
  ok "https://$DOMAIN/ returns 200"
else
  bad "https://$DOMAIN/ returned '$code' (want 200)"
fi

# 7. latest workflow run on main
run_status=$(gh run list -R "$OWNER/$REPO" --workflow pages.yml --branch main --limit 1 --json status --jq '.[0].status // ""' 2>/dev/null || true)
run_concl=$(gh run list -R "$OWNER/$REPO" --workflow pages.yml --branch main --limit 1 --json conclusion --jq '.[0].conclusion // ""' 2>/dev/null || true)
if [[ "$run_status" == "completed" && "$run_concl" == "success" ]]; then
  ok "latest main workflow run succeeded"
else
  bad "latest main workflow run status='$run_status' conclusion='$run_concl'"
fi

# 8. hub path reaches the new subdomain (GitHub Pages auto-redirect or static redirect)
hub_body=$(mktemp)
hub_headers=$(mktemp)
hub_code=$(curl -sS -o "$hub_body" -D "$hub_headers" -w '%{http_code}' --max-time 20 "https://www.tacoda.dev/$REPO/" 2>/dev/null || true)
if [[ "$hub_code" == "200" ]] && grep -q "$DOMAIN" "$hub_body"; then
  ok "hub path https://www.tacoda.dev/$REPO/ serves redirect to $DOMAIN"
elif [[ "$hub_code" =~ ^30[18]$ ]] && grep -qi "^location:.*$DOMAIN" "$hub_headers"; then
  ok "hub path https://www.tacoda.dev/$REPO/ redirects to $DOMAIN ($hub_code)"
else
  warn "hub path https://www.tacoda.dev/$REPO/ does not redirect to $DOMAIN yet (code '$hub_code')"
fi
rm -f "$hub_body" "$hub_headers"

# 9. old branch retirement (warning only)
if gh api "repos/$OWNER/$REPO/branches/gh-pages" >/dev/null 2>&1; then
  warn "gh-pages branch still exists (delete after verification)"
else
  ok "gh-pages branch retired"
fi

if [[ "$FAIL" -ne 0 ]]; then
  echo
  echo "verify-site: FAILED"
  exit 1
fi
echo
echo "verify-site: all checks passed"
