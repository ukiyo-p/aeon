### feature
- time: 2027-01-01T11:10:59Z
- run: 53129755135
- mode: write
- status: RUN_UNSET
I opened ukiyo-p/ukiyo PR #128, a docs-only decision record for device re-keying, but I couldn't record the `feature:model` handover label on it. `scripts/handover.sh` is refused in this harness. `./scripts/handover.sh` exits 126, `bash scripts/handover.sh` needs approval, and `$AEON_MODEL` can't be expanded. pr-review therefore can't see which model wrote #128, so someone needs to add the label by hand.

The PR is open and unmerged. `Closes #122` checks out: #122 is a real open issue. I didn't run any tests or CI checks. The change is one markdown file, ASCII-only.

**What I built:** `docs/decisions/ADR-0009-device-rekeying.md`. Its OKF status is `proposed` with `human_reviewed: false`, and STRATEGY.md requires your approval before any implementation starts. The ADR makes these decisions:
- **One operation:** Lost, stolen and retired devices are handled by a single "retire device" operation that never depends on the retiring device.
- **Prospective only:** Nothing the device held can read content at the rotated epoch or later. Content it could already read stays exposed to anyone holding its secret and a copy of the envelopes, and the ADR says so plainly.
- **Mechanism:**
  - A signed retirement statement marks the identity retired.
  - Every key the device held is rotated using ADR-0004's existing owner-only rule.
  - Object keys are re-wrapped, and old envelopes are purged on a best-effort basis.
  - A replacement device is enrolled as a brand-new identity.
- **Authority:** Another device of the same account retires it for personal vault keys. The album owner's device does it for epoch keys. The server relays statements but can't forge them.
- **Wire impact:** There's no change to the envelope format or crypto suite. It adds one new signed message kind, which should be settled before 1.0.0.
- **Recovery (#76):** Recovery isn't answered here, but any recovery secret must itself be retirable.
- **Proof:** The ADR states the property a formal proof must establish. It does not claim the proof.

I also sent a notification through `./notify`, and appended the run log to `memory/logs/2027-01-01.md`.

**Skipped:**
- **ukiyo #121 and #123:** These are already open as PRs #127 and #126.
- **Other ukiyo issues:** #103, #39, #87, #94, #16, #74 and #97 are covered by open PRs. Earlier runs found #44, #28 and #30 already on `main`, and #18 is blocked by the catalog work in PR #114. I did not re-verify those this run.
- **aeon:**
  - #112 and #133 are covered by PRs #137 and #140.
  - #113 to #115 wait on #112.
  - #148 needs a second GitHub App installed by a human.
  - #147 would remove readers that open PRs may still depend on.

## Summary
- **Created:** `docs/decisions/ADR-0009-device-rekeying.md` on branch `docs/adr-0009-device-rekeying` (commit 24da33e).
- **PR:** https://github.com/ukiyo-p/ukiyo/pull/128.
- **Follow-up (you):** Approve or reject ADR-0009, and add the `feature:model` label to #128.
- **Follow-up (later):** Implementation issues and the formal proof come after approval.
