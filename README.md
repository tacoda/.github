# tacoda/.github

Shared GitHub Actions workflows for tacoda.dev sites.

## Hugo Pages

`.github/workflows/hugo-pages.yml` builds a Hugo site, optionally runs
`tools/check-links.py --root public`, and deploys to GitHub Pages on pushes
(other than pull requests).

Call it from a site repo:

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
      link_check_allow: "/resources /about /projects"
```

Inputs: `hugo_version` (default `0.173.2`), `hugo_args` (default
`--gc --destination public`), `link_check` (default `true`), `link_check_allow`
(whitespace-separated `--allow` paths for `tools/check-links.py`).

Requirements: a `go.mod` at the repo root (Hugo Modules), and Pages source set
to GitHub Actions with a custom domain if needed.

## Project site migration

See [`MIGRATE_PROJECT_SITE.md`](MIGRATE_PROJECT_SITE.md) for the standard
procedure to move a project site to Hugo, its own subdomain, CNAME, Pages
settings, and tests.

After deploying a migrated project, run:

```sh
./scripts/verify-site.sh <repo> <subdomain>
```
