✅ Feature Built - ukiyo-p/ukiyo

**Feature Built - 2026-12-30 - ukiyo-p/ukiyo**

The archive's first real storage provider
Ukiyo can now put an archive copy on an object store. A new adapter talks to any
S3-compatible service - AWS S3, Cloudflare R2, Wasabi, a self-hosted gateway -
and it satisfies the same storage contract as the two adapters that already
existed. Before this change the archive could only write copies to a local disk
or to a simulation of one, so every durability promise in the product spec was
being kept by a stand-in rather than by storage that lives somewhere else.

Why this matters:
The product spec was amended on 2026-12-29 to say the first storage provider is
an S3-compatible object store, and that the local-filesystem and simulated
backends are development and test adapters that do not count as it. Decision
record ADR-0006 approved that, so what was left was pure implementation - and
nothing owned it. Issue #103 named the work, and the PRD's own acceptance list
calls a first provider adapter an acceptance item. Three earlier runs of this
skill skipped #103 believing the conformance suite could not be run here; this
run checked that premise, found it wrong, and built the thing.

What was built:
- `crates/storage/adapters/s3/src/lib.rs`: the adapter itself. Configuration is
  read from the environment (`UKIYO_S3_ENDPOINT`, `_BUCKET`, `_REGION`,
  `_PREFIX`, `_ACCESS_KEY_ID`, `_SECRET_ACCESS_KEY`); a missing variable is
  reported by name and never by value. Blobs are stored at
  `{prefix}/{identifier}`, identifiers that cannot safely become a key are
  refused rather than rewritten, and no operation can reach outside the prefix.
- The create-only rule, enforced three ways: a `HEAD` so a blob that already
  exists is refused without shipping a payload, a conditional `PUT`
  (`If-None-Match: *`) so a provider rejects a racing create before the bytes
  land, and a read-back that compares what was stored against what was sent. If
  the stored bytes are not the ones this call wrote, the answer is "already
  exists", never a success that counts a copy which is not there.
- `sync` states honestly what an object store offers: there is no client-side
  flush, so it confirms the provider's own commit point. A credential failure
  never quotes the provider's response, because those responses print the access
  key id and error reasons end up in operational records.
- `tests/conformance.rs`: all nine storage-contract rules, one test each, each in
  its own key prefix. With no object store configured they print a skip and the
  suite stays green for CI and forks; configured but unreachable, they fail, so a
  run that tested nothing cannot read as a pass.
- `scripts/local-s3.sh`: one command that downloads a pinned SeaweedFS release,
  verifies the checksum the release publishes, starts a real S3 gateway on
  loopback, makes a throwaway bucket with generated test-only credentials, runs
  the nine rules, and cleans up. No account, no Docker, free ports picked
  automatically.
- `README.md`: its role as the first production provider, configuration, the
  durability claim, read-after-write behaviour, cost and egress, and the limits.

How it works:
Signing, HTTP and XML parsing are deliberately not written here - PRD Security
rules out custom cryptography, so the adapter leans on `rust-s3`, which signs
with `hmac` and `sha2`. It is pulled in with only the `sync` and
`sync-rustls-tls` features and default features off, which matters because `sync`
keeps `tokio`, `reqwest` and `hyper` out of a workspace that has no async runtime
and `sync-rustls-tls` gives encrypted endpoints without OpenSSL. The only other
addition is the `http` crate, needed purely to build the header set carrying the
conditional-write precondition. The synchronous `BlobBackend` trait signature is
untouched, so no other crate in the workspace changed: the adapter absorbs the
blocking-on-network detail itself.

Verified, not asserted:
All nine conformance rules ran and passed against a live SeaweedFS 4.59 gateway
(checksum verified), twice - once through the script and once against a gateway
started by hand. The reopen rule is the one worth naming: it passes silently if a
backend claims it is not durable, so the claim here is explicit - the adapter
does declare durability, and the passing branch is the one that writes, syncs,
throws the client away and reads from a brand-new one. `cargo fmt --all
-- --check` and `cargo clippy -- -D warnings` are clean, `cargo test --workspace`
passes 316 tests, and in that provider-less CI shape the nine rules skip cleanly.
One disclosed gap: the suite exercises the read-back on every create but cannot
provoke a provider that returns different bytes, so that refusal is documented
rather than tested.

What's next:
#104 wires this suite into CI so provider semantics get checked on every pull
request, and #88 becomes the *later* provider on an independent failure domain,
which is the requirement this one deliberately does not claim to satisfy. Note
for whoever merges: the review queue is now eight open bot PRs on this repo, and
the workspace `Cargo.toml` member line overlaps with #100, #101 and #112 - a
one-line conflict in whichever lands second.

PR: https://github.com/ukiyo-p/ukiyo/pull/113

🔗 https://github.com/ukiyo-p/ukiyo/pull/113