✅ Feature Built - ukiyo-p/ukiyo

*Feature Built - 2026-12-19 - ukiyo-p/ukiyo*

**Metadata exposure and client/server boundaries**

Ukiyo encrypts media on the client, so the server never sees the photos. It still sees a great deal about them: how big each object is, when it was written and last read, which provider and account holds each copy, and how well protected each object is. This PR writes that down in one place, states which operations stay on the client and which run on the server, and says plainly where the encryption guarantee stops.

Why this matters:
The PRD's Security section requires that metadata leakage be documented, and issue #38 was the only P1 on the board with no dependencies and no open PR against it. Until now the whole claim rested on one sentence in a draft: "E2EE does not hide all metadata; document and minimize leakage." An archive that promises recoverability across provider failure cannot make honest security claims without the second half of that sentence, and reviewers of the crypto work (#37, #49) had nothing to check client-side claims against.

What was built:
- `docs/architecture/metadata-exposure.md` (new): three trust boundaries with a different adversary on each side; a client-side vs server-side operations table sourced row by row to the PRD, `security-architecture.md`, `ADR-0004` or the implementing crate; a per-party enumeration of what stays visible; nine stated limits of the guarantee; minimization rules concrete enough to review against code; and eight open decisions the design has not settled.
- `docs/threat-model/threat-model.md`: the four original paragraphs are unchanged. The single `Incomplete:` line becomes a `## Review status` section that names the same six areas and marks each one - metadata documented pending human review, client compromise / key compromise / recovery flows / supply chain / malicious updates explicitly still open with the reason.
- Both files carry OKF frontmatter: `version: 1`, `status: proposed`, `human_reviewed: false`, `reviewer: null`. Nothing is marked reviewed; OKF reserves that for macmiranda.

How it works:
Every exposure is tied to code that is already on `main`, so the table is a reading of the design rather than a guess about it. `storage_backend::StoredBlob { blob, size_bytes }` and `list()` in ascending identifier order are contract obligations on every adapter, which makes exact ciphertext sizes unavoidable rather than incidental - and since an AEAD adds deterministic overhead, an observer holding a candidate plaintext can confirm it by length alone. `storage_model::Replica` carries four per-object timestamps, `StorageResource` names provider, account, site, region, enclosure and device, `storage_policy::PolicyReport` exposes each object's verified count and deficit, and `storage_scheduler::JobJournal` keeps a durable replayable record of job progress. One finding came out of that reading: `JobEvent::Failed { reason }` is an unconstrained `String` written to an append-only file, so the minimization rules require reasons to be composed from error enums and identifiers, never payload bytes or user paths. The document also separates design statements from shipped behaviour throughout - `apps/*` and `services/*` are still stubs - and names the issue that has to close before each client-side row may be restated as implemented.

What's next:
Reviewers should check one editorial position in particular: the document says no traffic-analysis resistance may be claimed until padding or batching is designed. `security-architecture.md` was left untouched to keep the diff to two files; a follow-up can add OKF frontmatter there plus a back-link to the new document.

PR: https://github.com/ukiyo-p/ukiyo/pull/62
CI: `validate` (OKF producer validation) pass, `test` (fmt + workspace tests) pass. `mergeable=MERGEABLE`, `mergeStateStatus=CLEAN`.

🔗 https://github.com/ukiyo-p/ukiyo/pull/62