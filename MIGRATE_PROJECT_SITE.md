# Migrating a project site to Hugo

The standard procedure for moving a project's docs/site off a legacy
`gh-pages` branch (or an unhosted `docs/` folder) onto Hugo, its own
subdomain, and GitHub Actions Pages.

Applies to: `keystone`, `open-refinery`, `sigma`, `kiln`, `ghola`, `gauge`,
`harbor`, `caml`, `otto`, `reins`, `moonlighting`.

## 0. Prerequisites

- The shared theme `github.com/tacoda/tacoda-hugo-theme` has the layout/style
  for this site (e.g. `plexus` for docs sites). If it does not, add the style
  to the theme repo, tag a new version, and pin it here.
- The reusable workflow `tacoda/.github/.github/workflows/hugo-pages.yml@v1`
  is available.
- DNS access for `tacoda.dev`.

## 1. Branch and snapshot

```sh
cd ~/tacoda/<repo>
git fetch origin
git tag pre-hugo
git checkout -b hugo-migration
```

Do not delete the old `gh-pages` branch until step 8 passes.

## 2. Content and static files

- Choose the public content. Existing `gh-pages` pages and selected `docs/`
  files are candidates; internal ADRs, plans, and specs are not published
  unless explicitly chosen.
- Prefer Markdown content (`content/**/*.md`) for project docs. Keep raw HTML
  content only for bespoke pages, and only then add:

  ```toml
  [security]
    allowContent = ['^text/html$']
  ```

- Preserve existing URLs where possible. For old `.html` paths, either set
  `url` in front matter (`url = "/guide.html"`) or add `aliases` so the old
  link keeps working.
- Put static assets in `static/`.
- Add `static/CNAME`:

  ```
  <subdomain>
  ```

  e.g. `keystone.tacoda.dev`.

## 3. Hugo config and theme module

Create `hugo.toml`:

```toml
baseURL = "https://<subdomain>/"
title = "<Site title>"
disableKinds = ["taxonomy", "term", "RSS", "sitemap", "robotsTXT"]
disableHugoGeneratorInject = true

[module]
  [[module.imports]]
    path = "github.com/tacoda/tacoda-hugo-theme"

[params]
  site_name = "<subdomain>"
  style = "<plexus|seafoam|letterpress|...>"
```

Then:

```sh
hugo mod init github.com/tacoda/<repo>
hugo mod get github.com/tacoda/tacoda-hugo-theme@vX.Y.Z
```

Commit `go.mod` and `go.sum`.

If the repo already has a Go module and the Hugo build drags in its whole
dependency graph, vendor the theme with `hugo mod vendor` and commit `_vendor/`
(used for sigma, where CI otherwise failed downloading unrelated Go modules).

Copy `tools/check-links.py` from `tacoda.github.io` (it is written to scan
`public/` with `--root public`).

## 4. Workflow

Create `.github/workflows/pages.yml`:

```yaml
name: Hugo site

on:
  push:
    branches: [main]
  pull_request:
  workflow_dispatch:

concurrency:
  group: pages
  cancel-in-progress: false

jobs:
  pages:
    permissions:
      contents: read
      pages: write
      id-token: write
    uses: tacoda/.github/.github/workflows/hugo-pages.yml@v1
    with:
      hugo_version: "0.173.2"
```

If the site legitimately links to unbacked internal paths, add
`link_check_allow: "/path-a /path-b"`.

## 5. Local test gate (must pass before touching repo settings)

```sh
hugo --gc --destination public
python3 tools/check-links.py --root public
hugo server
```

- Open the homepage and each key page in the browser.
- Compare against the old site if one existed (titles, navigation, assets).
- Check every old URL you intend to keep returns either the page or a redirect.

## 6. DNS

Configured once at the DNS provider (wildcard now exists; add an exact record instead if a zone has no wildcard):

```
*.tacoda.dev.  CNAME  tacoda.github.io.
```

(Or add an exact `CNAME` for the subdomain if wildcards are not available.)

Verify:

```sh
dig +short <subdomain>
```

It should resolve to GitHub Pages IPs (`185.199.108.153`–`.111.153`).

**Record precedence:** an explicit DNS record always wins over the wildcard.
Existing subdomains such as `blog.tacoda.dev` keep their current records
(and their current host, e.g. Medium); the wildcard only covers subdomains
with no explicit record. Do not change existing subdomain records.

## 7. GitHub Pages settings

In the repo (UI: Settings → Pages) or API:

1. **Source**: GitHub Actions
2. **Custom domain**: `<subdomain>`
3. Wait for the DNS check to pass, then enable **Enforce HTTPS**.
4. Confirm the `github-pages` environment allows `main` (or has no branch
   restriction).

API form (adjust after checking the current state with
`gh api repos/tacoda/<repo>/pages`):

```sh
# enable/switch Pages to Actions
gh api -X PUT repos/tacoda/<repo>/pages -f build_type=workflow

# set custom domain
gh api -X PUT repos/tacoda/<repo>/pages -f cname=<subdomain>

# once the certificate is approved, enforce HTTPS
gh api -X PUT repos/tacoda/<repo>/pages -F https_enforced=true   # -F for boolean
```

Check:

```sh
gh api repos/tacoda/<repo>/pages --jq '{build_type, cname, https_enforced, cert: .https_certificate.state}'
```

## 8. PR, CI, merge, deploy

```sh
git push -u origin hugo-migration
gh pr create --draft --base main --head hugo-migration --fill
```

- Wait for the PR workflow: build + link check must pass.
- Mark the PR ready and merge to `main`.
- The same workflow deploys on push to `main`.
- Watch it: `gh run list -R tacoda/<repo> --limit 3`.

## 9. Post-deploy verification

From a checkout of `tacoda/.github`:

```sh
./scripts/verify-site.sh <repo> <subdomain>
```

It checks:

- repo `static/CNAME` matches `<subdomain>`
- `go.mod` imports the shared theme module
- `.github/workflows/pages.yml` calls the reusable workflow
- GitHub Pages: `build_type=workflow`, custom domain, HTTPS enforced,
  certificate approved
- DNS resolves to GitHub Pages
- `https://<subdomain>/` returns HTTP 200
- latest workflow run on `main` succeeded

Also spot-check key pages and old URLs with `curl -I`.

## 10. Update the hub (`tacoda.github.io`)

1. GitHub Pages normally redirects `https://www.tacoda.dev/<repo>/` to the new
   subdomain automatically once the project custom domain is set. Verify:

   ```sh
   curl -sI https://www.tacoda.dev/<repo>/ | grep -iE '^(HTTP|location)'
   ```

   Only if it does not redirect, add `static/<repo>/index.html` with a meta
   refresh to `https://<subdomain>/`.
2. Update the project card link in `assets/home.html` to `https://<subdomain>/`.
3. Update any static `href="/<repo>/"` links in hub content to the full
   `https://<subdomain>/` URL so they are external links.
4. Remove `<repo>` from the hub workflow's `link_check_allow` list and the
   check-links command in `README.md` if present.
5. Build + link-check, merge the hub change.

## 11. Retire old setup

- Tag the old site tip: `git tag pre-hugo origin/gh-pages && git push origin pre-hugo`.
- Delete the old `gh-pages` branch: `git push origin --delete gh-pages`.
- Remove any legacy Pages branch configuration.
- Update the migration status table in this file.

## 12. Rollback

Until step 9 passes:

- old site: keep `gh-pages` branch and `pre-hugo` tag
- rollback = revert the merge commit on `main`, set Pages source back to the
  `gh-pages` branch (Settings → Pages → Deploy from a branch), clear the
  custom domain, and restore the hub card link.
- To reset the custom domain via API: `gh api -X PUT repos/tacoda/<repo>/pages -f cname=""`.

## Migration status

| Project | Subdomain | Status |
|---|---|---|
| keystone | keystone.tacoda.dev | done (pilot, 2026-12-28) |
| open-refinery | open-refinery.tacoda.dev | done (2026-12-28) |
| sigma | sigma.tacoda.dev | done (2026-12-28) |
| kiln | kiln.tacoda.dev | done (2026-12-29) |
| ghola | ghola.tacoda.dev | done (2026-12-29) |
| gauge | gauge.tacoda.dev | done (2026-12-29) |
| harbor | harbor.tacoda.dev | done (2026-12-29) |
| caml | caml.tacoda.dev | done (2026-12-29) |
| otto | otto.tacoda.dev | done (2026-12-29) |
| reins | reins.tacoda.dev | done (2026-12-29) |
| moonlighting | moonlighting.tacoda.dev | done (2026-12-29) |
