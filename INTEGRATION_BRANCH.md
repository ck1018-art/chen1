# integration/all-my-prs

This branch is your **live-product code**. Architecture policy: **upstream is canonical.**

## Architecture policy

`origin/main` (tashfeenahmed/freellmapi) is the canonical source. Your fork is only used as a source of PR commits not yet merged upstream. Once a PR lands upstream, the script stops re-applying it.

## What's currently in this branch

| Layer | Source | Commits |
|---|---|---|
| Base | `origin/main` (canonical) | everything up to `b10e260` |
| Custom PR layer | fork `jasnoorgill/freellmapi` | cherry-picked from `CUSTOM_PR_COMMITS` in `scripts/update-integration-branch.sh` |

Currently layered fork PRs (re-applied on every update until upstream merges them):
- `47de027` — **PR #394**: chore(health): include platform and base_url in transport-error log

## Updating to the latest code

```bash
# Dry-run (see what would happen, no changes)
./scripts/update-integration-branch.sh --dry-run

# Update + deploy (build, restart service)
./scripts/update-integration-branch.sh --build

# Update only (no build, no restart)
./scripts/update-integration-branch.sh
```

The script:
1. Fetches `origin` (upstream)
2. Fast-forwards `integration/all-my-prs` to `origin/main`
3. Layers custom PR commits from `CUSTOM_PR_COMMITS` (skipping any that are now in upstream)
4. (optional) Builds the server and restarts the freellmapi systemd service

## Deploying this branch to the running service

```bash
git checkout integration/all-my-prs
npm run build:server
sudo systemctl restart freellmapi
```

The systemd unit (`/etc/systemd/system/freellmapi.service`) runs `/usr/bin/node server/dist/index.js` from `/root/freellmapi`, so the build directory is what matters, not the branch.

## Opening a new PR

1. Branch from `integration/all-my-prs`
2. Implement + test locally
3. Push to your fork (`fork push ...`)
4. Open PR against `tashfeenahmed/freellmapi:main`
5. While the PR is open: add its commit SHA to `CUSTOM_PR_COMMITS` in `scripts/update-integration-branch.sh` so the script keeps applying it locally
6. Once merged upstream: remove the SHA from `CUSTOM_PR_COMMITS` (the script will detect the matching subject and stop re-applying)

## Why "upstream is canonical" matters

The fork uses a different runtime architecture (`safe-fetch.ts` + `process-safety-net.ts` for late undici HTTP/2 stream errors). Upstream uses a centralized `proxyFetch` via `lib/proxy.js`. They are NOT compatible — picking one requires abandoning the other.

When upstream is canonical:
- Future upstream merges land cleanly (no architecture conflict)
- The fork's runtime guards are dropped; upstream's `proxyFetch` provides equivalent transport-error handling
- The "main branch is behind 276 commits… custom branch code stays safe but is not in the working tree after fast-forward" gotcha (from cross-session memory) is avoided: this branch *is* the fast-forwarded upstream + a minimal PR layer on top.

## PR status (as of 2026-06-27)

| PR | Status | Action |
|---|---|---|
| #392 ratelimit NULL-limit | Merged upstream as `8c9cf94` | None — script skips it |
| #393 embeddings dimensions | Merged upstream as `a8cdc3d` | None — script skips it |
| #394 health-log platform | Not yet merged upstream (only on `fork/chore/health-log-platform`) | Layered via `47de027` until upstream merges it |