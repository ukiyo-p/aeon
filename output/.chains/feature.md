✅ Feature Built - ukiyo-p/ukiyo - per-object DEK generation

*Feature Built - 2026-12-20 - ukiyo-p/ukiyo*

Per-object data encryption key generation
Ukiyo encrypts every object with its own random key, and until now the code had no notion of such a key at all - just a helper that returned 32 random bytes. `DataEncryptionKey` is that notion: a type you can only obtain by generating it, whose bytes you can read but never write, and which refuses to exist at all when the operating system cannot supply randomness.

Why this matters:
The PRD's Security section requires "per-object random DEKs", and #60 was filed because nothing in the codebase said what generating one means. Key reuse or a key derived from a parent is a silent, catastrophic failure for an encrypted archive: it would never show up in an integrity or durability check, only in a future cryptanalysis. #37 landed the vetted primitives last night, which unblocked this, and #17 (client-side object encryption and key wrapping) is meant to be built on top of it - so the contract had to be pinned before wrapping starts consuming keys.

What was built:
- `crates/crypto/src/lib.rs`: `DataEncryptionKey`, a 32-byte key type with a private field. `generate()` takes no argument - no seed, no RNG, no info string - so there is nothing a caller can supply and nothing to replay. `expose_secret()` returns a shared reference, so the bytes can leave for sealing or wrapping but never come back in. The type derives nothing: no `Clone`, `Copy`, `PartialEq` or `Hash`.
- `crates/crypto/src/lib.rs`: a new `CryptoError::RandomnessUnavailable` variant, and a generation path built on `try_fill_bytes` instead of `fill_bytes`. A source that fails, or that fails halfway through filling the buffer, produces an error and no key. This is the crate's one deliberate departure from `random_bytes`, which panics - a client that cannot make a key has to refuse the upload, and it cannot refuse from inside a panic.
- `crates/crypto/src/lib.rs`: a hand-written `Debug` impl that renders `DataEncryptionKey(<redacted>)`. Deriving `Debug` on a key type means every `unwrap`, every failed assertion and every debug log line prints the key.
- `crates/crypto/src/lib.rs`: 7 new tests (crate goes 14 → 21), including 10,000 generated keys with no duplicate and none all-zero, both randomness-source failure modes, rotation to a key that cannot read the ciphertext it replaced, `Debug` redaction, and a scan of the crate's own source asserting the public interface is exactly `generate` and `expose_secret`.

How it works:
`generate()` delegates to a private `generate_from_source` bounded to `RngCore + CryptoRng` and binds it to `OsRng`, the same source the primitives layer uses, so a DEK comes only from vetted randomness and is never derived from a password, an account key or another key - a derivation chain would let whoever holds the parent recover every object below it. The privacy of the field plus the absence of a constructor is what makes generation opaque; a test reads `lib.rs` back through `include_str!` and asserts the exact set of public signatures, because Rust cannot assert the absence of an API at run time and a `from_bytes` added later would otherwise compile cleanly with every other test still green. No dependency was added or changed: `CryptoRng`, `RngCore` and `Error` all come from the `rand_core` the crate already has. Every load-bearing rule was mutation-checked and each mutation reverted before pushing - a swallowed source error, a constant key, a source that succeeds without entropy, a disclosing `Debug`, and a public `from_bytes` were each caught, the last one by the source scan alone.

What's next:
#17 (client-side object encryption and versioned key wrapping) now has a key to consume rather than a convention to invent, and #39 (key hierarchy and epoch keys) has the precedent for a type whose freshness is enforced by its interface. Left flagged in the PR rather than changed: `generate_nonce` and `generate_salt` still panic when randomness is unavailable, and nonce reuse is as fatal as a missing key - fixing that changes four public signatures, which is wider than this issue.

PR: https://github.com/ukiyo-p/ukiyo/pull/66

🔗 https://github.com/ukiyo-p/ukiyo/pull/66