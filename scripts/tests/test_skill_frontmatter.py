#!/usr/bin/env python3
"""Unit tests for scripts/skill_frontmatter.py - the shared SKILL.md hook reader.

Run: python3 scripts/tests/test_skill_frontmatter.py

ADR-0001 D2 accepted two scoped readers rather than a YAML dependency, and #133
replaces them with this one. The tests here are therefore doing two different jobs:
pinning the behaviour the runtime and the config gate now depend on, and pinning the
properties a YAML parser brings that the line readers could not express - duplicate
keys, tags that execute, and malformed documents all have to fail closed rather than
resolve to something plausible.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.dirname(HERE))
import skill_frontmatter as sf  # noqa: E402

READER = os.path.join(ROOT, "scripts", "skill_frontmatter.py")


def doc(body):
    return "---\nname: t\n" + body + "---\nbody\n"


def parse(body):
    return sf.read_document(doc(body))


def run(*args, stdin=None):
    proc = subprocess.run(
        [sys.executable, READER] + list(args),
        input=stdin,
        capture_output=True,
        text=True,
        cwd=ROOT,
    )
    return proc.returncode, proc.stdout, proc.stderr


class TestHookLists(unittest.TestCase):
    def test_block_list_keeps_order(self):
        result = parse("metadata:\n  pre:\n    - scripts/b.sh\n    - scripts/a.sh\n")
        self.assertEqual(result["pre"], ["scripts/b.sh", "scripts/a.sh"])

    def test_flow_list_parses(self):
        result = parse("metadata:\n  pre: [scripts/a.sh, scripts/b.sh]\n")
        self.assertEqual(result["pre"], ["scripts/a.sh", "scripts/b.sh"])

    def test_legacy_top_level_key_reads(self):
        result = parse("pre:\n  - scripts/a.sh\n")
        self.assertEqual(result["pre"], ["scripts/a.sh"])
        self.assertEqual(result["errors"], [])

    def test_empty_list_is_not_an_error(self):
        result = parse("metadata:\n  pre: []\n")
        self.assertEqual(result["pre"], [])
        self.assertEqual(result["errors"], [])

    def test_scalar_instead_of_list_is_rejected(self):
        result = parse("metadata:\n  pre: scripts/a.sh\n")
        self.assertEqual(result["pre"], [])
        self.assertIn("must be a list", " ".join(result["errors"]))

    def test_mapping_instead_of_list_is_rejected(self):
        result = parse("metadata:\n  pre:\n    path: scripts/a.sh\n")
        self.assertEqual(result["pre"], [])
        self.assertIn("must be a list", " ".join(result["errors"]))

    def test_non_string_entry_is_rejected(self):
        result = parse("metadata:\n  pre:\n    - [scripts/a.sh]\n")
        self.assertEqual(result["pre"], [])
        self.assertIn("every entry must be a script path", " ".join(result["errors"]))

    def test_post_reads_separately_from_pre(self):
        result = parse("metadata:\n  pre:\n    - scripts/a.sh\n  post:\n    - scripts/b.sh\n")
        self.assertEqual(result["pre"], ["scripts/a.sh"])
        self.assertEqual(result["post"], ["scripts/b.sh"])


class TestPathShape(unittest.TestCase):
    """Every rejected form has to name itself the way the callers' assertions say."""

    def reject(self, path, fragment):
        result = parse("metadata:\n  pre:\n    - %s\n" % path)
        self.assertEqual(result["pre"], [], path)
        self.assertIn(fragment, " ".join(result["errors"]))

    def test_github_expression(self):
        self.reject("scripts/${{ runner.os }}.sh", "cannot carry a GitHub expression")

    def test_traversal(self):
        self.reject("scripts/../../etc/x.sh", "cannot traverse the checkout")

    def test_inline_shell(self):
        self.reject("echo hi", "no inline shell")

    def test_remote_url(self):
        self.reject("https://example.com/x.sh", "no remote URL")

    def test_absolute_path(self):
        self.reject("/etc/passwd.sh", "no inline shell")

    def test_wrong_extension(self):
        self.reject("scripts/tool.py", "no inline shell")

    def test_valid_nested_path_accepted(self):
        result = parse("metadata:\n  pre:\n    - scripts/lib/deep-name_1.sh\n")
        self.assertEqual(result["pre"], ["scripts/lib/deep-name_1.sh"])

    def test_one_bad_path_does_not_hide_its_siblings(self):
        result = parse("metadata:\n  pre:\n    - scripts/a.sh\n    - echo hi\n    - scripts/b.sh\n")
        self.assertEqual(result["pre"], ["scripts/a.sh", "scripts/b.sh"])
        self.assertEqual(len(result["errors"]), 1)


class TestCacheMap(unittest.TestCase):
    def test_nested_map_reads_every_attribute(self):
        result = parse(
            "metadata:\n  cache:\n    paths: ~/.foundry\n    salt: v1\n"
            "    key-file: skills/x/project/package-lock.json\n    restore-keys: \"true\"\n"
        )
        self.assertEqual(result["cache"]["paths"], ["~/.foundry"])
        self.assertEqual(result["cache"]["salt"], "v1")
        self.assertEqual(result["cache"]["key-file"], "skills/x/project/package-lock.json")
        self.assertEqual(result["cache"]["restore-keys"], "true")
        self.assertEqual(result["errors"], [])

    def test_block_list_paths(self):
        result = parse("metadata:\n  cache:\n    paths:\n      - ~/.a\n      - ~/.b\n")
        self.assertEqual(result["cache"]["paths"], ["~/.a", "~/.b"])

    def test_flow_list_paths(self):
        result = parse("metadata:\n  cache:\n    paths: [~/.a, ~/.b]\n")
        self.assertEqual(result["cache"]["paths"], ["~/.a", "~/.b"])

    def test_quoted_and_bare_booleans_agree(self):
        quoted = parse("metadata:\n  cache:\n    paths: ~/a\n    restore-keys: \"true\"\n")
        bare = parse("metadata:\n  cache:\n    paths: ~/a\n    restore-keys: true\n")
        self.assertEqual(quoted["cache"], bare["cache"])
        self.assertEqual(bare["cache"]["restore-keys"], "true")

    def test_false_is_rendered_lowercase(self):
        result = parse("metadata:\n  cache:\n    paths: ~/a\n    restore-keys: yes\n")
        self.assertEqual(result["cache"]["restore-keys"], "true")

    def test_numeric_salt_becomes_text(self):
        result = parse("metadata:\n  cache:\n    paths: ~/a\n    salt: 2\n")
        self.assertEqual(result["cache"]["salt"], "2")

    def test_date_salt_stays_literal_text(self):
        result = parse("metadata:\n  cache:\n    paths: ~/a\n    salt: 2026-01-01\n")
        self.assertEqual(result["cache"]["salt"], "2026-01-01")
        self.assertEqual(result["errors"], [])

    def test_float_salt_keeps_its_trailing_zero(self):
        result = parse("metadata:\n  cache:\n    paths: ~/a\n    salt: 1.10\n")
        self.assertEqual(result["cache"]["salt"], "1.10")

    def test_octal_looking_salt_is_not_converted(self):
        result = parse("metadata:\n  cache:\n    paths: ~/a\n    salt: 010\n")
        self.assertEqual(result["cache"]["salt"], "010")

    def test_unknown_attribute_fails_closed(self):
        result = parse("metadata:\n  cache:\n    paths: ~/a\n    max-size: 1GB\n")
        self.assertIn("unknown metadata.cache key: max-size", " ".join(result["errors"]))

    def test_inline_value_is_not_a_map(self):
        result = parse("metadata:\n  cache: ~/.foundry\n")
        self.assertEqual(result["cache"]["paths"], [])
        self.assertIn("must be a map of attributes", " ".join(result["errors"]))

    def test_a_following_key_closes_the_map(self):
        result = parse(
            "metadata:\n  cache:\n    paths: ~/x\n    salt: v3\n  mode: read-only\n  category: dev\n"
        )
        self.assertEqual(result["cache"]["salt"], "v3")
        self.assertEqual(result["errors"], [])

    def test_empty_cache_map_is_not_an_error(self):
        result = parse("metadata:\n  cache:\n")
        self.assertEqual(result["cache"]["paths"], [])
        self.assertEqual(result["errors"], [])


class TestFailClosed(unittest.TestCase):
    def test_malformed_yaml_names_itself(self):
        result = parse("metadata:\n  pre:\n - a\n  - b\n")
        self.assertIn("not valid YAML", " ".join(result["errors"]))

    def test_yaml_slip_without_hooks_is_not_a_hook_error(self):
        result = parse("name: t\ndescription: Use when: the user asks\n")
        self.assertEqual(result["errors"], [])
        self.assertEqual(result["pre"], [])

    def test_repeated_non_hook_key_is_not_a_hook_error(self):
        result = parse("tags:\n  - a\ntags:\n  - b\n")
        self.assertEqual(result["errors"], [])

    def test_duplicate_key_is_refused_not_last_wins(self):
        result = parse("metadata:\n  cache:\n    paths: ~/a\n    salt: v1\n  cache:\n    paths: ~/b\n")
        self.assertIn("duplicate frontmatter key", " ".join(result["errors"]))
        self.assertEqual(result["cache"]["paths"], [])

    def test_duplicate_key_inside_cache_is_refused(self):
        result = parse("metadata:\n  cache:\n    paths: ~/a\n    paths: ~/b\n")
        self.assertIn("duplicate frontmatter key", " ".join(result["errors"]))

    def test_top_level_sequence_is_not_a_mapping(self):
        result = sf.read_document("---\n- just\n- a list\n---\nbody\n")
        self.assertIn("frontmatter must be a mapping", " ".join(result["errors"]))

    def test_yaml_tag_does_not_execute(self):
        text = doc(
            "metadata:\n  pre: !!python/object/apply:os.system ['echo pwned > /tmp/nope']\n"
        )
        result = sf.read_document(text)
        self.assertFalse(os.path.exists("/tmp/nope"))
        self.assertEqual(result["pre"], [])
        self.assertTrue(result["errors"])

    def test_no_frontmatter_reads_as_nothing(self):
        result = sf.read_document("# Title\n\nSome prose.\n")
        self.assertEqual(result["pre"], [])
        self.assertEqual(result["errors"], [])

    def test_body_rule_is_not_mistaken_for_frontmatter(self):
        result = sf.read_document("# Title\n\n---\n\nmetadata:\n  pre:\n    - scripts/a.sh\n")
        self.assertEqual(result["pre"], [])

    def test_empty_frontmatter(self):
        result = sf.read_document("---\n---\nbody\n")
        self.assertEqual(result["pre"], [])
        self.assertEqual(result["errors"], [])


class TestLineShapes(unittest.TestCase):
    def test_crlf(self):
        text = "---\r\nname: x\r\nmetadata:\r\n  pre:\r\n    - scripts/a.sh\r\n---\r\nbody\r\n"
        self.assertEqual(sf.read_document(text)["pre"], ["scripts/a.sh"])

    def test_trailing_comment_is_stripped(self):
        result = parse("metadata:\n  pre:\n    - scripts/a.sh  # staged by #112\n")
        self.assertEqual(result["pre"], ["scripts/a.sh"])

    def test_quoted_path(self):
        result = parse("metadata:\n  pre:\n    - \"scripts/a.sh\"\n")
        self.assertEqual(result["pre"], ["scripts/a.sh"])

    def test_leading_blank_line_before_fence(self):
        text = "\n---\nmetadata:\n  pre:\n    - scripts/a.sh\n---\n"
        self.assertEqual(sf.read_document(text)["pre"], ["scripts/a.sh"])


class TestRecords(unittest.TestCase):
    def test_record_stream_shape(self):
        result = parse(
            "metadata:\n  pre:\n    - scripts/a.sh\n  post:\n    - scripts/b.sh\n"
            "  cache:\n    paths:\n      - ~/x\n    salt: v2\n"
        )
        self.assertEqual(
            sf.records_for(result),
            ["pre\tscripts/a.sh", "post\tscripts/b.sh", "cachepath\t~/x", "cache\tsalt\tv2"],
        )

    def test_scalar_and_block_paths_collapse_to_one_kind(self):
        scalar = sf.records_for(parse("metadata:\n  cache:\n    paths: ~/x\n"))
        block = sf.records_for(parse("metadata:\n  cache:\n    paths:\n      - ~/x\n"))
        self.assertEqual(scalar, block)

    def test_errors_arrive_as_bad_records(self):
        records = sf.records_for(parse("metadata:\n  cache:\n    paths: ~/x\n    nope: 1\n"))
        self.assertTrue(any(r.startswith("bad\tunknown metadata.cache key: nope") for r in records))


class TestScalarReader(unittest.TestCase):
    def test_top_level_and_nested(self):
        result = parse("category: dev\nmetadata:\n  mode: read-only\n")
        self.assertEqual(sf.scalar_for(result, "category"), "dev")
        self.assertEqual(sf.scalar_for(result, "mode"), "read-only")

    def test_absent_key_is_empty(self):
        self.assertEqual(sf.scalar_for(parse("category: dev\n"), "nope"), "")

    def test_boolean_renders_lowercase(self):
        self.assertEqual(sf.scalar_for(parse("attest: True\n"), "attest"), "true")

    def test_list_is_not_a_scalar(self):
        self.assertEqual(sf.scalar_for(parse("requires:\n  - A\n  - B\n"), "requires"), "")


class TestPatternParity(unittest.TestCase):
    """The three copies of the D1 pattern must stay one pattern."""

    def read(self, rel):
        with open(os.path.join(ROOT, rel), encoding="utf-8") as handle:
            return handle.read()

    def test_matches_the_node_gate(self):
        js = self.read("scripts/validate-config.js")
        found = re.search(r"const HOOK_SCRIPT_RE = /(.+)/;", js)
        self.assertIsNotNone(found, "the gate no longer declares its hook pattern")
        self.assertEqual(found.group(1).replace("\\/", "/"), sf.HOOK_PATH_RE.pattern)

    def test_matches_the_bash_runtime(self):
        sh = self.read("scripts/skill-hooks.sh")
        found = re.search(r"readonly HOOK_PATTERN='([^']+)'", sh)
        self.assertIsNotNone(found, "the runtime no longer declares its hook pattern")
        # The runtime writes \\. because a single-quoted bash assignment keeps both
        # characters; glibc ERE collapses the redundant escape back to \.
        self.assertEqual(found.group(1).replace("\\\\", "\\"), sf.HOOK_PATH_RE.pattern)

    def test_cache_keys_match_the_node_gate(self):
        js = self.read("scripts/validate-config.js")
        self.assertIn(
            "const CACHE_ATTR_KEYS = [%s];" % ", ".join("'%s'" % k for k in sf.CACHE_KEYS), js
        )


class TestCli(unittest.TestCase):
    def test_json_over_stdin(self):
        rc, stdout, _ = run("--json", "-", stdin=doc("metadata:\n  pre:\n    - scripts/a.sh\n"))
        self.assertEqual(rc, 0)
        payload = json.loads(stdout)
        self.assertEqual(payload[0]["pre"], ["scripts/a.sh"])
        self.assertEqual(payload[0]["errors"], [])

    def test_records_over_a_file(self):
        path = os.path.join(ROOT, "skills", "feature", "SKILL.md")
        rc, stdout, _ = run("--records", path)
        self.assertEqual(rc, 0)
        self.assertEqual(stdout, "", "the shipped feature skill declares no hooks")
        rc, stdout, _ = run("--records", "-", stdin=doc("metadata:\n  pre:\n    - scripts/a.sh\n"))
        self.assertEqual((rc, stdout), (0, "pre\tscripts/a.sh\n"))

    def test_batch_reports_every_file(self):
        missing = os.path.join(ROOT, "skills", "does-not-exist", "SKILL.md")
        real = os.path.join(ROOT, "skills", "feature", "SKILL.md")
        rc, stdout, _ = run("--json", real, missing)
        self.assertEqual(rc, 0)
        payload = json.loads(stdout)
        self.assertEqual(len(payload), 2)
        self.assertTrue(payload[1]["errors"], "an unreadable file must carry its own error")

    def test_key_flag(self):
        rc, stdout, _ = run("--key", "name", os.path.join(ROOT, "skills", "feature", "SKILL.md"))
        self.assertEqual((rc, stdout.strip()), (0, "feature"))

    def test_no_path_is_a_usage_error(self):
        rc, _, stderr = run("--json")
        self.assertEqual(rc, 2)
        self.assertIn("no SKILL.md given", stderr)

    def test_unknown_option_is_a_usage_error(self):
        self.assertEqual(run("--nope", "-")[0], 2)


class TestReviewFindings(unittest.TestCase):
    def test_block_scalar_path_cannot_forge_a_record(self):
        result = parse("metadata:\n  cache:\n    paths: |\n      ~/x\n      pre\tscripts/evil.sh\n")
        records = sf.records_for(result)
        self.assertFalse(any(r.startswith("pre\t") for r in records))
        self.assertFalse(any(r.startswith("cachepath\t") for r in records))
        self.assertTrue(any(r.startswith("bad\tcache paths contains a tab or newline") for r in records))
        for record in records:
            self.assertEqual(record.count("\n"), 0)

    def test_salt_with_a_newline_cannot_forge_a_record(self):
        result = parse('metadata:\n  cache:\n    salt: "v1\\npre\\tscripts/evil.sh"\n')
        records = sf.records_for(result)
        self.assertFalse(any(r.startswith("cache\tsalt") for r in records))
        self.assertFalse(any(r.startswith("pre\t") for r in records))
        self.assertTrue(any("cache salt contains a tab or newline" in r for r in records))

    def test_error_messages_cannot_carry_a_record_break(self):
        result = parse('metadata:\n  pre:\n    - "scripts/a.sh\\nbad\\tforged"\n')
        for record in sf.records_for(result):
            self.assertEqual(record.count("\n"), 0)
            self.assertEqual(record.count("\t"), 1 if record.startswith("bad") else record.count("\t"))

    def test_top_level_hooks_run_before_nested_ones(self):
        result = parse("metadata:\n  pre:\n    - scripts/nested.sh\npre:\n  - scripts/top.sh\n")
        self.assertEqual(result["pre"], ["scripts/top.sh", "scripts/nested.sh"])

    def test_unclosed_fence_is_an_error_not_no_hooks(self):
        result = sf.read_document("---\nname: t\nmetadata:\n  pre:\n    - scripts/a.sh\n")
        self.assertEqual(result["pre"], [])
        self.assertIn("never closed", " ".join(result["errors"]))

    def test_byte_order_mark_does_not_hide_the_frontmatter(self):
        text = "\ufeff---\nmetadata:\n  pre:\n    - scripts/a.sh\n---\n"
        self.assertEqual(sf.read_document(text)["pre"], ["scripts/a.sh"])

    def test_non_mapping_metadata_is_an_error(self):
        result = parse("metadata: just-a-string\n")
        self.assertIn("metadata must be a mapping", " ".join(result["errors"]))

    def test_a_non_utf8_file_is_its_own_finding_not_a_crash(self):
        with tempfile.TemporaryDirectory() as tmp:
            bad = os.path.join(tmp, "SKILL.md")
            with open(bad, "wb") as handle:
                handle.write(b"---\nname: \xff\xfe\n---\n")
            good = os.path.join(ROOT, "skills", "feature", "SKILL.md")
            rc, stdout, _ = run("--json", bad, good)
        self.assertEqual(rc, 0)
        payload = json.loads(stdout)
        self.assertEqual(len(payload), 2)
        self.assertIn("not valid UTF-8", " ".join(payload[0]["errors"]))
        self.assertEqual(payload[1]["errors"], [])


if __name__ == "__main__":
    unittest.main(verbosity=1)
