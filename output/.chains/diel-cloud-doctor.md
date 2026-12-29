## diel-cloud-doctor

- **Scope**: full instance (no `var`); config resolved to `diel-cloud.yml` (`aeon.yml` absent, no dual-config warning; `scripts/parse-diel-cloud-config.sh` present so check 1 N/A; no `.mcp.json` so check 7 N/A)
- **Checks run**:
  - 1 unquoted `schedule:` — N/A (yq parser present)
  - 2 duplicate skill keys — clean (`validate-config.js` PASS: 96 skills, no dups)
  - 3 unconfigured skills — clean (0 disk-only `SKILL.md`)
  - 4 enabled missing `SKILL.md` — clean (10 enabled, all resolve; 3 chained refs too)
  - 5 `requires:` allowlist filter — clean
  - 6 `mode:` typos — clean (all values exactly `read-only` / `write`)
  - 7 `.mcp.json` vars — N/A (no file)
  - 8 multi-line `diel-cloud.yml` entries — clean
  - 9 `schedule:`/`cron:` in `SKILL.md` frontmatter — clean
  - 10 unquoted `harness:`/`model:` overrides — clean
  - 11 `category:` values — clean
  - 12 daily-log heading shape — clean
- **Findings**: **clean** (0 critical, 0 warn)
- **Notification**: none sent (clean config → silence per skill)
- **End-state**: `DIELCLOUD_DOCTOR_CLEAN`

## Summary
Linted the full Diel Cloud instance config (`diel-cloud.yml` + all `skills/*/SKILL.md`) across all 12 doctor checks; every structural invariant holds, so no findings were reported and no notification was sent. Read-only: no files modified. Prior clean run was logged 2026-12-28; config has only the operator's harness/model swap since, and all checks still pass.
