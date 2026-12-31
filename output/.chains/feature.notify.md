ℹ️ ukiyo: ADR-0008 merged - HPKE for device key wrapping

**Feature Built - 2026-12-31 - ukiyo-p/ukiyo**

ADR-0008: HPKE for device key wrapping, and what it does not fix

The archive wraps a key to another device today using static-static X25519, which means a device's long-term agreement secret protects every envelope it ever produced or received. This ADR decides to move that wrapping to HPKE (RFC 9180) in base mode, records why, and states the limits plainly. It decides; it implements nothing - #116 asked for the decision record only.

Why this matters:
`docs/threat-model/threat-model.md` still lists key compromise as "explicitly still open ... there is no re-keying or containment path yet", and PR #111 says it outright on `DeviceKey`: "No forward secrecy yet." #17 is next to build versioned key wrapping on top of that scheme, and #117 just recorded that `PROTOCOL_VERSION` is unstable until 1.0.0. So the decision is nearly free now and needs a formal compatibility argument after 1.0.0. Triggered by open GitHub issue #116, filed at the operator's request yesterday.

What was built:
- `docs/decisions/ADR-0008-hpke-device-key-wrapping.md` (new, 156 lines, docs-only): the decision, its compromise model, its wire consequences, and the alternatives with the reason each fails.

How it works:
Adopt HPKE with `KEM_X25519_HKDF_SHA256`, `KDF_HKDF_SHA256`, and `AEAD_EXPORT_ONLY` - HPKE derives the wrapping key and seals nothing, so the envelope keeps XChaCha20-Poly1305 with its 24-byte nonce and its existing AAD. One fresh ephemeral keypair per envelope, never reused across the several envelopes of one grant, because the ephemeral public value travels in the clear and reuse would link a whole fan-out to one operation. Authenticated modes are rejected, and that is the sharpest point in the record: `mode_auth` folds `DH(sk_s, pk_r)` into the shared secret, so a later theft of the sender's long-term key recovers the key exactly as it does today - the option that looks stronger is the one that undoes the purchase. Zeroization is adopted for the key types, with two limits named (clones of a `WrappingKey`, and no claim about swap or core dumps). Post-quantum is deferred with the cost measured rather than waved at: an `ML-KEM-768` ciphertext is 1088 bytes, about 1.09 GB of extra catalog bytes for 100,000 objects across 10 devices, and the ADR states that deferring means a quantum adversary reads envelopes recorded today without stealing any key. On the wire it is a new `CryptoSuite` (2), not a `PROTOCOL_VERSION` bump - #106 built that field for exactly this, and `UnsupportedCrypto` already reports a wrapping mismatch apart from a malformed payload.

Written against code, not against the issue text: `crates/crypto` and `crates/protocol` at `c1efbba`, and `crates/key-hierarchy` on PR #111's branch for the constructors and the format byte. No certified document was edited - `security-architecture.md`, `threat-model.md` and `metadata-exposure.md` are named as needing human edits, following ADR-0007's precedent, because editing one resets `human_reviewed`.

What's next:
The operator merged it at 11:25:49Z (commit `026e508` on `main`, with `do-not-merge` still on it - the same override used for #115), and the certification bot then set ADR-0008 to `status: accepted`, `human_reviewed: true`, `reviewer: macmiranda`, so #116 closed as COMPLETED and the approval its last criterion asked for has happened. That unblocks the follow-ups the ADR names: #17 building wrapping on `CryptoSuite` 2, an ephemeral-secret and HPKE-export API in `crypto`, a zeroization pass across the key types, and suite-keyed golden vectors for #106. Post-quantum stays a deferral with a re-entry trigger, and the three certified documents it wants edited (`security-architecture.md`, `threat-model.md`, `metadata-exposure.md`) are still human edits. Also worth noting: the ruleset now has `require_code_owner_review: true`, which yesterday's run recorded as missing.

PR: https://github.com/ukiyo-p/ukiyo/pull/118 (MERGED by macmiranda at 2026-12-31T11:25:49Z; `validate`, `test` and `certify` checks all green before the merge)