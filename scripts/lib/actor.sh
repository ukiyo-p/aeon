#!/usr/bin/env bash
# Shared actor-resolution primitives for scripts that need to know which
# GitHub login the current token acts as.
#
# Three token kinds reach these scripts:
#   1. A PAT (GH_GLOBAL) — can read /user, which answers the login directly.
#   2. The Actions GITHUB_TOKEN — /user returns HTTP 403; the token acts as
#      github-actions[bot].
#   3. A GitHub App installation token — /user also returns HTTP 403, but the
#      token acts as "<app-slug>[bot]", not github-actions[bot].
#
# `gh auth status` answers the same question without /user and names an App
# bot correctly; a plain Actions token still resolves to github-actions[bot]
# through it. The full resolver (try /user, fall back to auth status, fall
# back to github-actions[bot]) lives in each consumer because the error
# semantics differ: some fail closed on non-403 errors, others do not. This
# file provides the two primitives they all share.

# A login is alphanumeric with hyphens, and a bot's ends in "[bot]". Anything
# else must not reach an --author filter or a trust filter: a filter keyed on
# a value that is not a login matches nothing, which is the failure these
# guards exist to surface.
valid_login() { [[ "${1:-}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\[bot\])?$ ]]; }

# The account gh is logged in as, without reading /user. gh reports this on
# stderr; the active account wins when more than one is configured.
auth_status_login() {
  gh auth status 2>&1 | awk '
    /Logged in to .* account / {
      for (i = 1; i <= NF; i++) if ($i == "account") { login = $(i + 1); if (first == "") first = login }
    }
    /Active account: true/ { if (login != "") { print login; active = 1; exit } }
    END { if (active != 1 && first != "") print first }
  '
}
