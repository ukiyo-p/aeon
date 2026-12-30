✅ Feature Built - ukiyo-p/ukiyo

**Feature Built - 2026-12-30 - ukiyo-p/ukiyo**

Key hierarchy and versioned epoch key management

Ukiyo encrypts your media so that only your devices can read it. That promise needs a structure behind it: one master secret for the account, a key pair per device, a key per personal vault, and a rotating key for every shared album. This adds that structure as code. It also adds the rules for who is allowed to create a shared album's keys, and what has to happen before a key is handed to someone else's device.

Why this matters:
Until now the hierarchy existed only as a description in a design document. Shared album encryption, member removal, and revocation all sit on top of it, so none of them had anything to call. This was the P0 item on the board, and it had been skipped by four earlier runs on purpose: the decision about who generates album epoch keys was still listed as an open question, and the operating rules forbid building an unapproved architecture decision in a security-critical component. That changed at 10:27 UTC today, when the owner recorded the answer in ADR-0004 and merged it. This run is the first that could build it.

What was built:
- crates/key-hierarchy/src/lib.rs: account root material, drawn at random or stretched from a passphrase; device key pairs; per-vault keys derived from the root; shared album keyrings that hold every epoch; authenticated key envelopes; and a grant type that lets one ciphertext be readable from several authorized contexts at once
- AlbumKeyring: create an album, rotate to a fresh epoch on a membership change, read any past epoch, and see which owner device attested each one
- KeyEnvelope: wrap a key under a vault, an album epoch, or a single device, then re-wrap it under a new epoch without ever touching the stored object
- to_bytes / from_bytes: the opaque form a server can store and relay, which refuses truncated, extended, and unknown-format input instead of panicking on it
- crates/key-hierarchy/Cargo.toml and Cargo.toml: the crate joins the workspace with no new external dependency

How it works:
The three decisions in ADR-0004 are enforced by constructors, so an implementation cannot skip one by forgetting to check. An album binds one owner device when it is created, and a rotation is accepted only if the owner's Ed25519 signature verifies and only for the very next version, so a stale replay or a skipped version is refused. The only way to make an epoch key draws from the operating system and takes no previous key, which is what keeps a rotated epoch unrelated to anything a removed member still holds. Before a key can go to another device, its fingerprint must match what the owner observed out of band; that fingerprint covers the device id, its version, and both public keys, so a server that swaps in its own key produces a different value and is rejected. Every envelope records which recipient and which key version protects it, and both are authenticated, so editing a recorded version to downgrade a grant to an old epoch destroys the tag. Revocation stays prospective on purpose: content already shared is not yanked, and an object moves to a new epoch by re-wrapping its key rather than by re-encrypting the archive.

Two limits are stated in the code and the PR rather than hidden. Key agreement is static-static, so there is no forward secrecy yet; that needs an ephemeral keypair API the crypto crate does not expose. And this crate wraps 32-byte secrets instead of reaching into crypto's per-object key type, because that type deliberately refuses to hand out its bytes, and opening it up would undo a guarantee an earlier change pinned. Wiring the per-object key into an envelope is issue #17's job.

What's next:
#17 (object encryption and key wrapping) composes a per-object data key with these envelopes, and #40 (epoch rotation on membership change) builds on the keyring. Board note: the only ai-build candidate on ukiyo, #103, the S3 provider adapter, was evaluated for the first time and skipped. Its acceptance criteria need nine conformance rules to pass against a live S3 endpoint while also requiring those tests to skip when credentials are absent, so in this runner the first production provider would ship with its behaviour never exercised and CI green because of the skips.

PR: https://github.com/ukiyo-p/ukiyo/pull/111

Verification: 31 tests in the new crate, 332 across the workspace, all passing, no existing test changed. Formatting and clippy clean. Both security guards were checked by breaking them on purpose: removing the owner-signature check fails the owner test, and removing the key-commitment check fails the endorsement test. Both were reverted before the commit.

🔗 https://github.com/ukiyo-p/ukiyo/pull/111