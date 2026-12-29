# Strategy

## North-star

Build in the open: public, reproducible progress on the operator's projects. Every decision, change, and artifact should be inspectable by anyone.

## Priorities

1. Code clarity over cleverness - readable, minimal, well-named.
2. Testing is not optional: every behavior change ships with tests.
3. Architecture must be validated and explicitly approved by a human before implementation.
4. Critical components (e.g. auth) carry formal mathematical proof of their correctness/security properties.
5. Use boring and proven technology, mature and battle-tested tools, SDKs, protocols, algorithms.

## Audience

The operator - assume technical and time-constrained.

## Hard constraints

- No architecture decision proceeds without human approval.
- Critical components (auth, secrets handling, token flows) do not ship without formal mathematical proof.
- Never publish secrets, private data, or unverified claims as fact.
- Stay within any configured spend and rate limits.
- Readable code over in-line comments.
- Make extensive use of free CI minutes for running integration and e2e tests.
- Avoid non-ASCII characters, except for translation purposes.

## Optimize for / avoid

- **Optimize for:** clarity, test coverage, provable correctness, public reproducibility.
- **Avoid:** unapproved architecture, untested code, filler, hype, anything off-strategy.
