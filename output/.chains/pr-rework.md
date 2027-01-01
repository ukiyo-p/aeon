### pr-rework
- time: 2027-01-01T19:50:13Z
- run: 53189953943
- mode: write
- status: RUN_UNSET
I reworked ukiyo-p/ukiyo#113 and pushed the fixes to its branch as `2390bd9`. I could not run the connect-time probe against a real SeaweedFS gateway (`local-s3.sh` needed approval), so it has only run against a fake server.

`cargo test -p s3_adapter` passes, and clippy (`-D warnings`) and fmt are clean. That is 11 unit tests, including the new probe, redaction, durability and missing-bucket tests. The 9 conformance rules printed skip lines and passed, because no provider was configured.

**Fixed**
- **Critical, create-only (`lib.rs:497`):** `S3Backend::connect` now writes a throwaway key twice with `If-None-Match: *`. It requires a `412` on the second write, deletes the key, and refuses to connect if the second write is accepted. The error names the backend and bucket. The module docs and README no longer claim the read-back enforces create-only.
- **Durability (`lib.rs:490`):** `durable_reopen` is now an `S3Config` field that defaults to `false`, and `capabilities()` reports it. Only the conformance test sets it to `true`.
- **Credentials in `Debug` (`lib.rs:143`):** `Debug` for `S3Config` is written by hand and redacts both keys.
- **Missing bucket (`lib.rs:406`):** `NoSuchBucket` is now `Unavailable` for `get`, `sync` and `delete`. `sync` does an extra GET on a 404, because HEAD has no body to tell the two cases apart.
- **SeaweedFS digest (`local-s3.sh:77`):** the script now checks the download against a SHA-256 pinned in the script, and no longer fetches the `.md5`. Other versions need `SEAWEEDFS_SHA256`. The pinned digest comes from a download that also matched the published md5.
- **Maintainer decisions:** addressing style (`Path` by default) and a backend name are now `S3Config` fields, and the name appears in errors. The name can also be set with an optional `UKIYO_S3_NAME` variable, which I added.

I replied on the 11 threads this push addresses. I left two threads open on purpose. Configuring several backends from the environment is deferred to #131. The 60-second request timeout has no recorded decision, so I didn't guess.

The handover is recorded and the `need:rework` label check is done. The run log is in `memory/logs/2027-01-01.md`, and I sent a success notification.

## Summary
- Reworked ukiyo-p/ukiyo#113 (1 critical, 4 issues, 2 maintainer decisions): https://github.com/ukiyo-p/ukiyo/pull/113
- Files changed on the PR branch: `crates/storage/adapters/s3/{README.md, scripts/local-s3.sh, src/lib.rs, tests/conformance.rs}`
- Follow-up for the operator:
  - Run `scripts/local-s3.sh` in CI or locally to confirm SeaweedFS answers `412` to the probe.
  - Decide the request timeout.
  - Decide how several backends are configured (#131).
