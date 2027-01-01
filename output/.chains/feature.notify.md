### feature
- time: 2027-01-01T11:10:59Z
- run: 53129755135
- mode: write
- status: RUN_UNSET
ℹ️ Feature Built: ukiyo ADR-0009

**Feature Built - 2027-01-01 - ukiyo-p/ukiyo**

ADR-0009: device re-keying as prospective containment (proposed, needs your approval)
A decision record for what happens when a device's long-term secret may be stolen, lost or retired. It decides one operation, "retire device", and states exactly what it does and does not protect.

Why this matters:
ADR-0008 gave the grantor forward secrecy and named the recipient side as undecided, and the threat model still says key compromise has no containment path. Left open, the clients in #73 and #84 would each invent their own device-replacement behaviour, which becomes a wire commitment once 1.0.0 ships (#117). Triggered by open issue #122.

What was built:
- docs/decisions/ADR-0009-device-rekeying.md: new ADR, docs only, OKF status `proposed`, `human_reviewed: false`. Covers the loss model, who authorizes, what happens to existing envelopes, wire impact, interaction with revocation and ADR-0008, recovery, alternatives, and the certified documents a human must edit.

How it works:
Lost, stolen and retired devices are one operation that never depends on the device itself. A signed retirement statement marks the identity dead, every key the device held is rotated using ADR-0004's existing owner-only independent-key rule, object keys are re-wrapped, and superseded envelopes are purged best-effort. A replacement is ordinary enrolment of a new identity. Authority follows what is protected: another device of the account for vault keys, the album owner for epoch keys, with the server relaying but unable to forge. No change to CryptoSuite or the envelope format; one new signed message kind to settle before 1.0.0. The ADR states the property a proof must establish and does not claim the proof.

Limit stated plainly: content the device could already read stays exposed to anyone holding its secret and a copy of the envelopes. Retirement protects what comes after.

What's next:
Your approval, then implementation issues (key hierarchy, protocol message, catalog, clients) and the formal argument. Recovery (#76) is constrained, not answered: a recovery secret must itself be retirable.

Note: the `feature:model` handover label could not be recorded on this PR (handover.sh is refused in this harness), so it needs adding by hand.

PR: https://github.com/ukiyo-p/ukiyo/pull/128

🔗 https://github.com/ukiyo-p/ukiyo/pull/128
