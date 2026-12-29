✅ PRD Issues - 2026-12-29

## PRD Issues - 2026-12-29 (second run)

The PRD changed under us this afternoon, and it created real work.

**What changed:** ukiyo-p/ukiyo PR #102 (merged 17:47 UTC, human reviewed and OKF certified) named the first storage provider. `docs/product/PRD.md` now says: "The first storage provider is an S3-compatible object store. Local filesystem and simulated backends are development and test adapters. A later provider must use an independent failure domain." Initial acceptance adds: "The first provider adapter targets an S3-compatible object store." ADR-0006 records the decision as accepted with a human reviewer, and the PR states plainly that "The S3 adapter itself is not implemented in this PR". This morning's run found zero new work because that clause did not exist yet.

**Filed 2 issues** (both `ai-build`, no other labels; priority in the body):

| Issue | Title | Priority | Effort | Depends on |
|---|---|---|---|---|
| [#103](https://github.com/ukiyo-p/ukiyo/issues/103) | Implement the S3-compatible first-provider storage adapter | P1 | L | none (assumption: `storage-contract` on main is the gate, so not #28/#46) |
| [#104](https://github.com/ukiyo-p/ukiyo/issues/104) | Run the S3-compatible adapter conformance suite in CI against a live object store | P1 | M | #103 |

Both are grounded in what is actually on `main`: the sync `BlobBackend` trait, the nine `storage-contract` rules, the documented "Adding a backend" recipe, and a `cargo-test.yml` that has no service container - which is why #104 exists separately. Without it, every CI run would skip exactly the rules that prove the first durable provider works, because #103 correctly requires clean skips when no endpoint is configured. #104 uses a job-local object store (for example MinIO), so it spends free CI minutes instead of a paid account.

**Needs your eyes - overlap with #88.** #88 ("Add a second storage backend adapter on an independent failure domain") deliberately refuses to pick a provider and lists S3-compatible as one of three candidates, including a remote/network filesystem and a second machine's local disk. The amended PRD puts the independent-failure-domain requirement on "a later provider", so #88 finished with either non-S3 candidate would not satisfy the first-provider clause. I filed #103 rather than treating it as a duplicate, and said so in both issue bodies. Suggested follow-up: rescope #88 to the later provider and note that ADR-0006 settled its open decision. This skill does not edit existing issues, so that is yours.

**Skipped:** ukiyo-p/aeon has no `docs/prd/` or `docs/product/` documents - clean skip, nothing filed there. Deferred with no PRD support: a provider beyond #88 (the PRD names none), `infrastructure/`, `tools/`, a clippy CI gate, accessibility. `services/media-worker` stays human-gated by #92's own ADR-approval criterion.

**Counts:** repos checked 2, PRDs read 1, planned 2, created 2, duplicates skipped 0, failures 0.