## PRD → Issues: 3 new issues filed

**Repo:** ukiyo-p/ukiyo
**PRD:** [docs/product/PRD.md](https://github.com/ukiyo-p/ukiyo/blob/main/docs/product/PRD.md)
**Mode:** create

### Coverage analysis

Reviewed 31 existing issues (14 closed, 17 open) against the PRD. Most requirements (REQ-STO-001-012), security goals, and user stories are already covered. Three gaps identified and filed:

### New issues

| # | Title | Priority | Complexity | Dependencies |
|---|-------|----------|------------|--------------|
| [#72](https://github.com/ukiyo-p/ukiyo/issues/72) | User account management and authentication service | P0 | L | #37, #39 |
| [#73](https://github.com/ukiyo-p/ukiyo/issues/73) | Web client for browsing and managing the archive | P1 | L | #17, #18, #19, #72 |
| [#74](https://github.com/ukiyo-p/ukiyo/issues/74) | Operator interface for protection status inspection and repair | P2 | M | #43, #59 |

### Rationale

- **#72** - PRD requires "family multi-user access" and "user-controlled keys" but no issue covers the auth service binding identity to the key hierarchy.
- **#73** - PRD goal: "Mobile and web browsing experience." Mobile is covered (#21, #45); no web client tracked.
- **#74** - PRD user story: "Operators inspect protection status, repair replicas and migrate safely." Underlying data exists (#13, #59, #43) but no operator-facing interface.

**ukiyo-p/aeon:** No PRD found - skipped.