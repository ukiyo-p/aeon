# Slack → GitHub Actions Worker

This directory contains the source and Wrangler configuration for the
`slack-github-workflow` Cloudflare Worker. The Worker began as a copy of the
deployed script; GitHub App authentication and repository dispatch now use the
Octokit SDK. The dedicated CI job validates syntax, unit tests, and the Wrangler
bundle.

The Worker accepts Slack Events API requests at:

`https://slack-github-workflow.maurelio-dev.workers.dev/slack/events`

It validates Slack request signatures, returns Slack URL-verification
challenges, filters for `app_mention`, enforces the configured sender allowlist,
and sends a `repository_dispatch` event to `ukiyo-p/aeon`. The event uses the
`slack-message` event type, which `.github/workflows/messages.yml` already
handles like `telegram-message`.

## Local development

Use Node.js 22 or newer. The Worker uses the official Octokit SDK (`octokit` 5.0.7) for GitHub App authentication and REST API requests.

```sh
cp .dev.vars.example .dev.vars
# Fill in the four secret values in .dev.vars.
npm install
npm run dev
```

The `.dev.vars` file is ignored by Git. Never commit it.

## Runtime configuration

The non-secret variables are in [wrangler.toml](wrangler.toml):

- `ALLOWED_SLACK_USER_IDS`
- `GITHUB_OWNER`
- `GITHUB_REPOSITORY`

The Worker requires these existing Cloudflare secret bindings. Octokit's App client signs the GitHub App JWT, creates and caches installation access tokens, and refreshes them before expiry; the Worker does not construct JWTs or call the token endpoint manually:

| Secret | Purpose |
| --- | --- |
| `SLACK_SIGNING_SECRET` | Verifies Slack Events API signatures. |
| `GITHUB_APP_ID` | GitHub App identifier used for authentication. |
| `GITHUB_APP_PRIVATE_KEY` | GitHub App private key PEM. |
| `GITHUB_INSTALLATION_ID` | Installation used to obtain a repository-scoped token. |

Set or rotate these values in Cloudflare Workers & Pages → 
`slack-github-workflow` → Settings → Variables and Secrets. The repository
contains only the required secret names, never their values. Wrangler checks
that all four bindings exist before deployment.

The GitHub App installation needs **Contents: read and write** access to
`GITHUB_OWNER/GITHUB_REPOSITORY` (the permission that authorizes
`repository_dispatch`). The `messages.yml` workflow must exist on the
repository's default branch.

## CI deployment

The workflow
[`deploy-slack-webhook.yml`](../../.github/workflows/deploy-slack-webhook.yml)
deploys the Worker when files under `apps/slack-webhook/` change on `main`,
or when manually dispatched from `main`.

Add one repository Actions secret:

- `CLOUDFLARE_API_TOKEN`: an account-owned Cloudflare API token with Workers
  **Editor** access scoped to this Worker (or the Workers product scope).

The Cloudflare account ID is already recorded in `wrangler.toml`, so no
separate account-ID secret is needed. The workflow performs a credential-free
Wrangler dry run before deployment.

## Manual deployment

From this directory:

```sh
npm install
npm run check
npm test
npm run dry-run
CLOUDFLARE_API_TOKEN=... npm run deploy
```
