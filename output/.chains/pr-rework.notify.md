### pr-rework
- time: 2027-01-01T19:50:13Z
- run: 53189953943
- mode: write
- status: RUN_UNSET
**PR Rework - 2027-01-01**
Found 1 PRs needing rework (1 blocked by review, 0 labeled needs-rework).
Reworked 1:
- [ukiyo-p/ukiyo#113](https://github.com/ukiyo-p/ukiyo/pull/113): 1 critical, 4 issues, plus the addressing-style and backend-name decisions. Pushed 2390bd9.

Not verified against a real SeaweedFS gateway (the script needed approval), so the new connect-time probe has only run against a fake server. Left open: several-backends config (#131) and the 60 s request timeout (no decision recorded).
