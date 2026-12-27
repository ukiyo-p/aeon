#!/usr/bin/env python3
"""Tests for scripts/check_email_bounces.py.

The script is the send-email skill's delivery preflight and its contract is
advisory: it must always exit 0 and must never block the skill's own send, so
an unparseable env value or a draft path it cannot use must degrade to a
no-op instead of ending the run. Ledger folding, terminal-status skipping and
the draft flag are exercised over a recorded Resend response.
Run:  python3 scripts/tests/test_email_bounces.py
"""
import importlib.util
import io
import json
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/check_email_bounces.py"


def load_script():
    spec = importlib.util.spec_from_file_location("check_email_bounces", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class BounceCheck(unittest.TestCase):
    def setUp(self):
        self.mod = load_script()
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        self.mod.LEDGER = str(self.dir / "email-log.json")

    def write_ledger(self, rows):
        Path(self.mod.LEDGER).write_text(json.dumps(rows))

    def read_ledger(self):
        return json.loads(Path(self.mod.LEDGER).read_text())

    def run_main(self, emails, env=None):
        """Run main() with Resend responses keyed by email id."""
        out = io.StringIO()
        with mock.patch.dict(os.environ, env or {}, clear=True), \
             mock.patch.object(self.mod, "get_email", side_effect=lambda eid, key: emails[eid]), \
             redirect_stdout(out):
            rc = self.mod.main()
        return rc, out.getvalue()

    def row(self, **over):
        base = {
            "slug": "s",
            "to": "a@example.test",
            "subject": "hello",
            "resend_id": "re_1",
            "sent_at": "2099-01-01T00:00:00Z",
        }
        base.update(over)
        return base

    def test_missing_key_is_a_no_op(self):
        self.write_ledger([self.row()])
        rc, out = self.run_main({})
        self.assertEqual(rc, 0)
        self.assertIn("RESEND_API_KEY unset", out)
        self.assertEqual(self.read_ledger(), [self.row()])

    def test_missing_ledger_is_a_no_op(self):
        rc, out = self.run_main({}, {"RESEND_API_KEY": "k"})
        self.assertEqual(rc, 0)
        self.assertNotIn("BOUNCE_ALERT", out)

    def test_unparseable_lookback_env_still_runs(self):
        # An advisory script must not die at import on a bad env value.
        self.write_ledger([self.row()])
        rc, out = self.run_main(
            {"re_1": {"last_event": "delivered"}},
            {"RESEND_API_KEY": "k", "EMAIL_BOUNCE_LOOKBACK_DAYS": "thirty"},
        )
        self.assertEqual(rc, 0)
        self.assertEqual(self.read_ledger()[0]["delivery_status"], "delivered")

    def test_non_positive_lookback_env_falls_back(self):
        with mock.patch.dict(os.environ, {}, clear=True):
            self.assertEqual(self.mod.lookback_days(), 30)
        with mock.patch.dict(os.environ, {"EMAIL_BOUNCE_LOOKBACK_DAYS": "0"}, clear=True):
            self.assertEqual(self.mod.lookback_days(), 30)
        with mock.patch.dict(os.environ, {"EMAIL_BOUNCE_LOOKBACK_DAYS": "-2"}, clear=True):
            self.assertEqual(self.mod.lookback_days(), 30)
        with mock.patch.dict(os.environ, {"EMAIL_BOUNCE_LOOKBACK_DAYS": "7"}, clear=True):
            self.assertEqual(self.mod.lookback_days(), 7)

    def test_a_huge_lookback_env_is_clamped(self):
        # timedelta(days=...) raises OverflowError past ~2.7 million days, so an
        # oversized value must clamp instead of ending the run in a traceback.
        with mock.patch.dict(
            os.environ, {"EMAIL_BOUNCE_LOOKBACK_DAYS": "99999999"}, clear=True
        ):
            self.assertEqual(self.mod.lookback_days(), self.mod.MAX_LOOKBACK_DAYS)

    def test_a_huge_lookback_env_still_runs(self):
        self.write_ledger([self.row()])
        rc, out = self.run_main(
            {"re_1": {"last_event": "delivered"}},
            {"RESEND_API_KEY": "k", "EMAIL_BOUNCE_LOOKBACK_DAYS": "99999999"},
        )
        self.assertEqual(rc, 0)
        self.assertEqual(self.read_ledger()[0]["delivery_status"], "delivered")

    def test_a_delivered_row_becomes_terminal(self):
        self.write_ledger([self.row()])
        rc, out = self.run_main(
            {"re_1": {"last_event": "delivered"}}, {"RESEND_API_KEY": "k"}
        )
        self.assertEqual(rc, 0)
        self.assertEqual(self.read_ledger()[0]["delivery_status"], "delivered")
        self.assertIn("no new bounces", out)

    def test_a_terminal_row_is_not_polled_again(self):
        self.write_ledger([self.row(delivery_status="delivered")])
        rc, out = self.run_main({}, {"RESEND_API_KEY": "k"})
        self.assertEqual(rc, 0)
        self.assertIn("0 polled", out)

    def test_an_already_bounced_row_does_not_alert_twice(self):
        self.write_ledger([self.row(delivery_status="bounced")])
        rc, out = self.run_main({}, {"RESEND_API_KEY": "k"})
        self.assertEqual(rc, 0)
        self.assertNotIn("BOUNCE_ALERT", out)

    def test_a_new_bounce_alerts_on_the_first_line(self):
        self.write_ledger([self.row()])
        rc, out = self.run_main(
            {"re_1": {"last_event": "bounced", "bounce": {"type": "hard", "subType": "mailbox"}}},
            {"RESEND_API_KEY": "k"},
        )
        self.assertEqual(rc, 0)
        self.assertEqual(out.splitlines()[0], "BOUNCE_ALERT")
        row = self.read_ledger()[0]
        self.assertEqual(row["delivery_status"], "bounced")
        self.assertEqual(row["bounce"]["type"], "hard")
        self.assertIn("bounce", row)

    def test_a_hard_bounce_flags_the_source_draft(self):
        draft = self.dir / "draft.md"
        draft.write_text("---\nstatus: email-sent\nemail_to: a@example.test\n---\nbody\n")
        self.write_ledger([self.row(draft_path=str(draft))])
        rc, out = self.run_main(
            {"re_1": {"last_event": "bounced", "bounce": {"type": "hard"}}},
            {"RESEND_API_KEY": "k"},
        )
        self.assertEqual(rc, 0)
        self.assertEqual(out.splitlines()[0], "BOUNCE_ALERT")
        text = draft.read_text()
        self.assertIn("status: contact-unverified", text)
        self.assertIn("deliverability: bounced", text)

    def test_a_bounce_with_an_unusable_draft_path_does_not_end_the_run(self):
        # Advisory: a path the flag cannot use must leave the draft alone and
        # still record the bounce, not raise out of main().
        self.write_ledger([self.row(draft_path="../escape.md")])
        rc, out = self.run_main(
            {"re_1": {"last_event": "bounced", "bounce": {"type": "hard"}}},
            {"RESEND_API_KEY": "k"},
        )
        self.assertEqual(rc, 0)
        self.assertEqual(out.splitlines()[0], "BOUNCE_ALERT")
        self.assertEqual(self.read_ledger()[0]["delivery_status"], "bounced")

    def test_a_poll_error_is_skipped(self):
        self.write_ledger([self.row()])

        def boom(eid, key):
            raise OSError("network down")

        with mock.patch.object(self.mod, "get_email", side_effect=boom), \
             mock.patch.dict(os.environ, {"RESEND_API_KEY": "k"}, clear=True), \
             redirect_stdout(io.StringIO()) as out:
            rc = self.mod.main()
        self.assertEqual(rc, 0)
        self.assertIn("no new bounces", out.getvalue())
        self.assertEqual(self.read_ledger(), [self.row()])

    def test_a_cancelled_event_is_bucketed(self):
        self.write_ledger([self.row()])
        rc, out = self.run_main(
            {"re_1": {"last_event": "cancelled"}}, {"RESEND_API_KEY": "k"}
        )
        self.assertEqual(rc, 0)
        self.assertEqual(self.read_ledger()[0]["delivery_status"], "canceled")

    def test_an_aged_out_row_is_not_polled(self):
        self.write_ledger([self.row(sent_at="2000-01-01T00:00:00Z")])
        rc, out = self.run_main({}, {"RESEND_API_KEY": "k"})
        self.assertEqual(rc, 0)
        self.assertIn("0 polled", out)


if __name__ == "__main__":
    unittest.main()
