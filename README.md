# Aeon agent config repo

![Cron job status](https://api.cron-job.org/jobs/9183656/9dfe1752a547b8a1/status-7.svg)

## Local development

The root `package.json` fans every command out over the standalone apps, so the plain
path works with no extra tooling:

```bash
npm run bootstrap    # installs dashboard, cli, mcp-server, webhook, in the order apps/cli needs
npm run lint && npm run typecheck && npm run test
```

If you use [mise](https://mise.jdx.dev), `.mise.toml` carries the same entry points plus
the Node version each CI job installs, so a fresh checkout does not need a hand-built
toolchain:

```bash
mise trust . && mise install
mise run bootstrap
eval "$(mise activate bash)"   # or: mise exec -- npm run test
```

Tasks delegate to the `package.json` scripts they mirror, so `mise run <task>` and
`npm run <task>` do the same thing and npm stays fully supported. The apps keep their own
divergent pins - dashboard on `typescript@6`, mcp-server on `typescript@7`, no npm
workspaces anywhere - and `apps/dashboard/.mise.toml` and `apps/mcp-server/.mise.toml`
select the Node version their CI lanes use when you run from inside those directories.

Put machine-local tweaks in `.mise.local.toml` and secrets in `.env`; both are gitignored.
Never commit a token to `.mise.toml` - it is public. CI keeps using its own
`actions/setup-node` pins and does not read mise.

`scripts/tests/test_mise_config.sh` (lane 1) fails if a task drifts from its npm script, if
a pinned Node stops matching a CI job, or if an override file stops being ignored.