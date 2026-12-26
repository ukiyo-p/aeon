#!/usr/bin/env python3
"""Local tests for notify_format. Run: python3 scripts/tests/test_notify_format.py"""
import json
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import notify_format as nf  # noqa: E402


def fences_balanced(s: str) -> bool:
    return nf._fence_count(s) % 2 == 0


class TestPlainDashes(unittest.TestCase):
    def test_em_and_en_dash_become_hyphen(self):
        self.assertEqual(nf.plain_dashes("A \u2014 B, 1\u20132"), "A - B, 1-2")
        self.assertEqual(nf.plain_dashes(""), "")

    def test_renderers_get_no_dash_via_main(self):
        import subprocess
        fmt = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "notify_format.py")
        out = subprocess.run(
            [sys.executable, fmt, "slack", "--title", "T \u2014 x"],
            input="body \u2014 here \u2013 now", capture_output=True, text=True, check=True,
        ).stdout
        blocks = json.loads(out.splitlines()[0])["blocks"]
        self.assertEqual(blocks[0]["text"]["text"].split(" ", 1)[1], "T - x")
        self.assertEqual(blocks[1]["elements"][0]["elements"][0]["text"], "body - here - now")


class TestChunk(unittest.TestCase):
    def test_short_text_single_chunk_unchanged(self):
        self.assertEqual(nf.chunk("hello world", 3900), ["hello world"])

    def test_empty(self):
        self.assertEqual(nf.chunk("", 3900), [])
        self.assertEqual(nf.chunk("\n\n", 3900), [])

    def test_all_chunks_within_limit(self):
        text = "\n\n".join(f"para {i} " + "x" * 200 for i in range(50))
        for c in nf.chunk(text, 500):
            self.assertLessEqual(len(c), 500, f"chunk over limit: {len(c)}")

    def test_long_single_paragraph_hard_split(self):
        text = "y" * 5000
        chunks = nf.chunk(text, 1000)
        self.assertTrue(len(chunks) >= 5)
        for c in chunks:
            self.assertLessEqual(len(c), 1000)

    def test_never_splits_inside_fence(self):
        # a code block big enough to force a split must stay balanced per-chunk
        code = "```python\n" + "\n".join(f"line_{i} = {i}" for i in range(400)) + "\n```"
        text = "intro paragraph\n\n" + code + "\n\noutro paragraph"
        chunks = nf.chunk(text, 600)
        self.assertGreater(len(chunks), 1)
        for c in chunks:
            self.assertLessEqual(len(c), 600)
            self.assertTrue(fences_balanced(c), f"unbalanced fence in chunk:\n{c}")

    def test_reassembly_preserves_payload(self):
        # stripping rebalance fences + footers, the content survives a round trip
        text = "alpha\n\nbravo\n\ncharlie " + "z" * 1200
        chunks = nf.chunk(text, 400)
        joined = "".join(chunks).replace("```", "")
        for token in ("alpha", "bravo", "charlie"):
            self.assertIn(token, joined)


def no_unescaped_angle_outside_tags(s: str) -> bool:
    """True if every < / > in s belongs to a tag we emit (never a raw literal)."""
    # Remove all well-formed tags, then assert no stray < or > remain.
    stripped = nf.re.sub(r"</?[a-zA-Z][^>]*>", "", s)
    return "<" not in stripped and ">" not in stripped


class TestTelegramHtml(unittest.TestCase):
    def test_bold_double_star_becomes_b_tag(self):
        self.assertEqual(nf.md_to_telegram_html("**hi**"), "<b>hi</b>")
        self.assertEqual(nf.md_to_telegram_html("__hi__"), "<b>hi</b>")

    def test_heading_becomes_bold(self):
        self.assertEqual(nf.md_to_telegram_html("## Token Report"), "<b>Token Report</b>")

    def test_bullets_become_dots(self):
        self.assertEqual(nf.md_to_telegram_html("- one\n- two"), "• one\n• two")

    def test_link_preserved_as_anchor(self):
        out = nf.md_to_telegram_html("see [chart](https://x.com/foo)")
        self.assertIn('<a href="https://x.com/foo">chart</a>', out)

    def test_inline_code_escaped(self):
        out = nf.md_to_telegram_html("run `a < b && c`")
        self.assertIn("<code>a &lt; b &amp;&amp; c</code>", out)

    def test_angle_brackets_in_prose_escaped(self):
        out = nf.md_to_telegram_html("use <script> & stay safe")
        self.assertNotIn("<script>", out)
        self.assertIn("&lt;script&gt;", out)
        self.assertIn("&amp;", out)

    def test_table_flattened_with_bold_header(self):
        md = "| Asset | 24h |\n| --- | --- |\n| BTC | +3.2% |"
        out = nf.md_to_telegram_html(md)
        self.assertIn("<b>Asset</b> | <b>24h</b>", out)
        self.assertIn("BTC | +3.2%", out)
        self.assertNotIn("---", out)

    def test_fenced_code_becomes_pre(self):
        out = nf.md_to_telegram_html("```py\nx = 1 < 2\n```")
        self.assertIn('<pre><code class="language-py">x = 1 &lt; 2</code></pre>', out)

    def test_unbalanced_marker_stays_literal_and_safe(self):
        # a lone * must not open a tag or produce invalid HTML
        out = nf.md_to_telegram_html("price is 3 * 4 and *incomplete")
        self.assertTrue(no_unescaped_angle_outside_tags(out))
        self.assertNotIn("<i>", out)

    def test_snake_case_not_italicized(self):
        self.assertEqual(nf.md_to_telegram_html("call some_func_name now"),
                         "call some_func_name now")

    def test_realistic_body_is_valid_html(self):
        body = ("## Report\n\n**Verdict:** up\n\n- BTC **+3.2%** to `$68,400`\n"
                "- see [x](https://x.com/a?b=1&c=2)\n\n| A | B |\n| - | - |\n| 1 | 2 |")
        for c in nf.telegram(body, title="Daily", severity="info"):
            self.assertTrue(no_unescaped_angle_outside_tags(c), f"stray < or >:\n{c}")


class TestChannels(unittest.TestCase):
    def test_telegram_rendered_chunks_stay_within_limit_after_html_expansion(self):
        # A Markdown-first split can fit 3,400 source characters while the
        # rendered anchors expand the Telegram payload past its 3,900 limit.
        body = " ".join(
            f"[x](https://example.com/path/{i})" for i in range(1, 301)
        )
        chunks = nf.telegram(body, title="T", severity="info", limit=3900)
        self.assertGreater(len(chunks), 1)
        for rendered in chunks:
            self.assertLessEqual(len(rendered), 3900)
            self.assertEqual(rendered.count("<a "), rendered.count("</a>"))

    def test_telegram_adds_index_suffix_when_split(self):
        chunks = nf.telegram("p\n\n" + "x" * 9000, title="", severity="info", limit=3900)
        self.assertGreater(len(chunks), 1)
        self.assertIn("[1/", chunks[0])
        for c in chunks:
            self.assertLessEqual(len(c), 3900)

    def test_telegram_title_prefix(self):
        chunks = nf.telegram("body", title="Token Report", severity="warn")
        self.assertIn("Token Report", chunks[0])
        self.assertIn("⚠️", chunks[0])
        self.assertIn("<b>", chunks[0])

    def test_discord_returns_embeds_with_color(self):
        payloads = nf.discord("body text", title="Alert", severity="critical")
        self.assertEqual(len(payloads), 1)
        embed = payloads[0]["embeds"][0]
        self.assertEqual(embed["color"], nf.SEVERITY["critical"]["color"])
        self.assertIn("Alert", embed["title"])
        self.assertEqual(embed["description"], "body text")

    def test_discord_chunks_long_body_into_multiple_embeds(self):
        payloads = nf.discord("z" * 9000, title="X", severity="info", limit=4096)
        self.assertGreater(len(payloads), 1)
        for p in payloads:
            self.assertLessEqual(len(p["embeds"][0]["description"]), 4096)
        # title only on first embed
        self.assertIn("title", payloads[0]["embeds"][0])
        self.assertNotIn("title", payloads[1]["embeds"][0])

    def test_slack_block_kit_shape(self):
        [payload] = nf.slack("body", title="Heads up", severity="info")
        self.assertEqual(payload["blocks"][0]["type"], "header")
        self.assertEqual(payload["blocks"][1]["type"], "rich_text")
        self.assertEqual(payload["blocks"][1]["elements"][0]["type"], "rich_text_section")

    def test_slack_rich_text_blocks_within_limit(self):
        for payload in nf.slack("z" * 9000, title="", severity="info", limit=3000):
            for b in payload["blocks"]:
                if b["type"] == "rich_text":
                    self.assertLessEqual(nf._block_len(b), 3000)

    def test_buzz_returns_raw_markdown_with_title(self):
        chunks = nf.buzz("- a bullet\n- another", title="Daily", severity="warn")
        self.assertEqual(len(chunks), 1)
        # Markdown is passed through untouched (Buzz renders it natively); title is bolded.
        self.assertIn("**Daily**", chunks[0])
        self.assertIn("- a bullet", chunks[0])

    def test_buzz_chunks_within_limit_and_indexes(self):
        chunks = nf.buzz("z" * 40000, title="", severity="info", limit=15000)
        self.assertGreater(len(chunks), 1)
        n = len(chunks)
        for i, c in enumerate(chunks):
            self.assertLessEqual(len(c), 15000)
            self.assertTrue(c.rstrip().endswith(f"[{i + 1}/{n}]"))

    def test_buzz_chunks_stay_within_limit_once_the_index_grows_past_one_digit(self):
        # The [i/N] footer is appended after chunking and widens with the digits
        # of N, so a ten-chunk body used to land one character over the limit.
        chunks = nf.buzz(("a" * 14992 + "\n\n") * 10, title="", severity="info", limit=15000)
        self.assertGreater(len(chunks), 9, "the fixture must produce a two-digit chunk count")
        width = max(len(f"[{i + 1}/{len(chunks)}]") for i in range(len(chunks)))
        for c in chunks:
            self.assertLessEqual(len(c), 15000, f"footer of width {width} pushed a chunk over")

    def test_buzz_footer_survives_the_re_chunk(self):
        for paragraphs in (9, 10, 99, 100):
            chunks = nf.buzz(("a" * 14992 + "\n\n") * paragraphs,
                             title="", severity="info", limit=15000)
            n = len(chunks)
            for i, c in enumerate(chunks):
                self.assertLessEqual(len(c), 15000)
                self.assertTrue(c.rstrip().endswith(f"[{i + 1}/{n}]"),
                                f"{paragraphs} paragraphs, chunk {i + 1} lost its footer")

    def test_buzz_small_limit_still_bounds_every_chunk(self):
        # Cheap enough for CI: at a small limit the footer is a larger share of
        # the budget, which is where the post-chunk footer overflowed worst.
        chunks = nf.buzz(("a" * 192 + "\n\n") * 150, title="", severity="info", limit=200)
        self.assertGreater(len(chunks), 1)
        for c in chunks:
            self.assertLessEqual(len(c), 200)

    def test_buzz_unfit_footer_terminates_rather_than_looping(self):
        # A limit too small to hold any footer cannot be satisfied by reserving;
        # chunking must still return promptly instead of spinning.
        chunks = nf.buzz("a" * 500, title="", severity="info", limit=9)
        self.assertTrue(chunks)


# ---- Slack Block Kit rich text ---------------------------------------------
# Structural schema from https://docs.slack.dev/block-kit/formatting-with-rich-text/
# and the rich_text / header / rich_text_* reference pages.
_LEAF_FIELDS = {
    "text": {"text"}, "link": {"url"}, "emoji": {"name"}, "user": {"user_id"},
    "usergroup": {"usergroup_id"}, "channel": {"channel_id"}, "broadcast": {"range"},
}
_STYLE_KEYS = {"bold", "italic", "strike", "code"}


def assert_valid_slack_payload(tc, payload):
    """Fail unless payload matches the Block Kit rich text schema we emit."""
    tc.assertEqual(set(payload), {"text", "blocks"})
    tc.assertIsInstance(payload["text"], str)
    tc.assertTrue(payload["text"].strip(), "fallback text must not be empty")
    blocks = payload["blocks"]
    tc.assertTrue(0 < len(blocks) <= nf.SLACK_MAX_BLOCKS)

    def leaf(el, allowed):
        tc.assertIn(el["type"], allowed)
        for f in _LEAF_FIELDS[el["type"]]:
            tc.assertTrue(el[f], f"{el['type']}.{f} empty")
        if el["type"] == "text":
            tc.assertGreater(len(el["text"]), 0)
        if el["type"] == "broadcast":
            tc.assertIn(el["range"], ("here", "channel", "everyone"))
        if "style" in el:
            tc.assertTrue(el["style"])
            tc.assertLessEqual(set(el["style"]), _STYLE_KEYS)
            tc.assertTrue(all(v is True for v in el["style"].values()))

    for b in blocks:
        t = b["type"]
        if t == "header":
            tc.assertEqual(b["text"]["type"], "plain_text")
            tc.assertTrue(0 < len(b["text"]["text"]) <= 150)
        elif t == "divider":
            tc.assertEqual(set(b), {"type"})
        elif t == "context":
            tc.assertTrue(b["elements"])
        elif t == "rich_text":
            tc.assertTrue(b["elements"], "rich_text with no elements")
            for sub in b["elements"]:
                st = sub["type"]
                tc.assertTrue(sub["elements"], f"empty {st}")
                if st in ("rich_text_section", "rich_text_quote"):
                    for el in sub["elements"]:
                        leaf(el, _LEAF_FIELDS)
                elif st == "rich_text_preformatted":
                    for el in sub["elements"]:
                        leaf(el, {"text", "link"})
                        tc.assertNotIn("style", el)
                elif st == "rich_text_list":
                    tc.assertIn(sub["style"], ("bullet", "ordered"))
                    tc.assertIsInstance(sub["indent"], int)
                    tc.assertGreaterEqual(sub["indent"], 0)
                    if "offset" in sub:
                        tc.assertEqual(sub["style"], "ordered")
                        tc.assertGreater(sub["offset"], 0)
                    for item in sub["elements"]:
                        tc.assertEqual(item["type"], "rich_text_section")
                        tc.assertTrue(item["elements"])
                        for el in item["elements"]:
                            leaf(el, _LEAF_FIELDS)
                else:
                    tc.fail(f"unknown rich_text sub-element {st}")
        else:
            tc.fail(f"unexpected block type {t}")


def _only_rich(payloads):
    return [b for p in payloads for b in p["blocks"] if b["type"] == "rich_text"]


class TestSlackInline(unittest.TestCase):
    def test_styles(self):
        self.assertEqual(nf.slack_inline("a **b** *c* ~~d~~ `e`"), [
            {"type": "text", "text": "a "},
            {"type": "text", "text": "b", "style": {"bold": True}},
            {"type": "text", "text": " "},
            {"type": "text", "text": "c", "style": {"italic": True}},
            {"type": "text", "text": " "},
            {"type": "text", "text": "d", "style": {"strike": True}},
            {"type": "text", "text": " "},
            {"type": "text", "text": "e", "style": {"code": True}},
        ])

    def test_nested_emphasis_combines_styles(self):
        self.assertEqual(nf.slack_inline("**bold _both_**"), [
            {"type": "text", "text": "bold ", "style": {"bold": True}},
            {"type": "text", "text": "both", "style": {"bold": True, "italic": True}},
        ])

    def test_markdown_link_with_style(self):
        self.assertEqual(nf.slack_inline("see **[docs](https://x.io/a_b)**"), [
            {"type": "text", "text": "see "},
            {"type": "link", "url": "https://x.io/a_b", "text": "docs", "style": {"bold": True}},
        ])

    def test_bare_url_strips_trailing_punctuation(self):
        self.assertEqual(nf.slack_inline("go to https://x.io/p."), [
            {"type": "text", "text": "go to "},
            {"type": "link", "url": "https://x.io/p"},
            {"type": "text", "text": "."},
        ])

    def test_slack_angle_link(self):
        self.assertEqual(nf.slack_inline("<https://x.io|X>"),
                         [{"type": "link", "url": "https://x.io", "text": "X"}])

    def test_code_span_contents_not_reparsed(self):
        self.assertEqual(nf.slack_inline("`**a** https://x.io :x:`"),
                         [{"type": "text", "text": "**a** https://x.io :x:", "style": {"code": True}}])

    def test_slack_references(self):
        self.assertEqual(nf.slack_inline("<@U123> <#C456|general> <!subteam^S789|devs> <!here>"), [
            {"type": "user", "user_id": "U123"},
            {"type": "text", "text": " "},
            {"type": "channel", "channel_id": "C456"},
            {"type": "text", "text": " "},
            {"type": "usergroup", "usergroup_id": "S789"},
            {"type": "text", "text": " "},
            {"type": "broadcast", "range": "here"},
        ])

    def test_unknown_bang_reference_stays_text(self):
        self.assertEqual(nf.slack_inline("<!foo>"), [{"type": "text", "text": "<!foo>"}])

    def test_emoji_shortcode_but_not_times_or_snake_case(self):
        self.assertEqual(nf.slack_inline(":rocket: at 10:30:45 my_var_name"), [
            {"type": "emoji", "name": "rocket"},
            {"type": "text", "text": " at 10:30:45 my_var_name"},
        ])

    def test_unbalanced_markers_degrade_to_text(self):
        self.assertEqual(nf.slack_inline("2 * 3 and **open"),
                         [{"type": "text", "text": "2 * 3 and **open"}])


class TestSlackBlocks(unittest.TestCase):
    def render(self, md, title=""):
        payloads = nf.slack(md, title=title, severity="info")
        for p in payloads:
            assert_valid_slack_payload(self, p)
        return payloads

    def test_empty_body_and_title_yields_no_payload(self):
        self.assertEqual(nf.slack("", title="", severity="info"), [])
        self.assertEqual(nf.slack("\n\n  \n", title="", severity="info"), [])

    def test_title_only(self):
        [p] = self.render("", title="Ping")
        self.assertEqual([b["type"] for b in p["blocks"]], ["header"])
        self.assertEqual(p["text"], "\u2139\ufe0f Ping")

    def test_paragraphs_merge_into_one_section(self):
        [p] = self.render("first\nline two\n\nsecond")
        [b] = p["blocks"]
        self.assertEqual(b["elements"], [{"type": "rich_text_section", "elements": [
            {"type": "text", "text": "first\nline two\n\nsecond"}]}])

    def test_headings(self):
        [p] = self.render("# Big **one**\n### small\ntext")
        self.assertEqual(p["blocks"][0], {"type": "header", "text": {"type": "plain_text", "text": "Big one"}})
        sec = p["blocks"][1]["elements"][0]["elements"]
        self.assertEqual(sec[0], {"type": "text", "text": "small", "style": {"bold": True}})

    def test_header_truncated_to_150(self):
        [p] = self.render("## " + "h" * 400)
        self.assertEqual(len(p["blocks"][0]["text"]["text"]), 150)

    def test_divider(self):
        [p] = self.render("a\n\n---\n\nb")
        self.assertEqual([b["type"] for b in p["blocks"]], ["rich_text", "divider", "rich_text"])

    def test_code_fence_preformatted_with_language(self):
        [p] = self.render("```python\nx = 1  # **not bold**\n```")
        self.assertEqual(p["blocks"][0]["elements"], [{
            "type": "rich_text_preformatted", "language": "python",
            "elements": [{"type": "text", "text": "x = 1  # **not bold**"}]}])

    def test_empty_code_fence_dropped(self):
        self.assertEqual(nf.slack("```\n```", title="", severity="info"), [])

    def test_quote(self):
        [p] = self.render("> quoted **bold**\n> line 2")
        q = p["blocks"][0]["elements"][0]
        self.assertEqual(q["type"], "rich_text_quote")
        self.assertEqual(q["elements"][0], {"type": "text", "text": "quoted "})
        self.assertEqual(q["elements"][-1], {"type": "text", "text": "\nline 2"})

    def test_nested_lists_use_indent_and_offset(self):
        md = "1. one\n2. two\n   - sub a\n   - sub b\n     - deep\n3. three"
        [p] = self.render(md)
        subs = p["blocks"][0]["elements"]
        shape = [(s["style"], s["indent"], s.get("offset", 0), len(s["elements"])) for s in subs]
        self.assertEqual(shape, [
            ("ordered", 0, 0, 2),
            ("bullet", 1, 0, 2),
            ("bullet", 2, 0, 1),
            ("ordered", 0, 2, 1),  # numbering continues at 3
        ])

    def test_ordered_list_start_number_kept(self):
        [p] = self.render("5. five\n6. six")
        self.assertEqual(p["blocks"][0]["elements"][0]["offset"], 4)

    def test_blank_line_between_items_keeps_list(self):
        [p] = self.render("- a\n\n- b")
        subs = p["blocks"][0]["elements"]
        self.assertEqual(len(subs), 1)
        self.assertEqual(len(subs[0]["elements"]), 2)

    def test_table_flattened(self):
        [p] = self.render("| A | B |\n|---|---|\n| 1 | [x](https://x.io) |")
        els = p["blocks"][0]["elements"][0]["elements"]
        self.assertEqual(els[0], {"type": "text", "text": "A", "style": {"bold": True}})
        self.assertIn({"type": "link", "url": "https://x.io", "text": "x"}, els)

    def test_long_paragraph_split_across_blocks(self):
        md = " ".join("word%d" % i for i in range(2000))
        payloads = self.render(md)
        rich = _only_rich(payloads)
        self.assertGreater(len(rich), 1)
        for b in rich:
            self.assertLessEqual(nf._block_len(b), 3000)
        text = "".join(e["text"] for b in rich for s in b["elements"] for e in s["elements"])
        self.assertEqual(text, md)  # nothing lost or duplicated

    def test_long_code_block_split_keeps_all_lines(self):
        code = "\n".join("line_%d = %d" % (i, i) for i in range(800))
        payloads = self.render("```\n" + code + "\n```")
        pres = [s for b in _only_rich(payloads) for s in b["elements"]]
        self.assertTrue(all(s["type"] == "rich_text_preformatted" for s in pres))
        self.assertEqual("".join(s["elements"][0]["text"] for s in pres), code)

    def test_long_ordered_list_split_continues_numbering(self):
        md = "\n".join("%d. item %s" % (i + 1, "x" * 100) for i in range(100))
        payloads = self.render(md)
        lists = [s for b in _only_rich(payloads) for s in b["elements"]]
        self.assertGreater(len(lists), 1)
        seen = 0
        for s in lists:
            self.assertEqual(s.get("offset", 0), seen)
            seen += len(s["elements"])
        self.assertEqual(seen, 100)

    def test_many_blocks_split_into_messages_with_part_footer(self):
        md = "\n\n---\n\n".join("para %d" % i for i in range(60))
        payloads = self.render(md, title="Big")
        self.assertGreater(len(payloads), 1)
        n = len(payloads)
        for i, p in enumerate(payloads):
            self.assertLessEqual(len(p["blocks"]), nf.SLACK_MAX_BLOCKS)
            self.assertEqual(p["blocks"][-1]["elements"][0]["text"], "Part %d/%d" % (i + 1, n))
        self.assertEqual(payloads[0]["blocks"][0]["type"], "header")
        self.assertNotEqual(payloads[1]["blocks"][0]["type"], "header")

    def test_fallback_text_is_plain_and_bounded(self):
        [p] = self.render("**hi** [there](https://x.io)", title="T")
        self.assertEqual(p["text"], "\u2139\ufe0f T\nhi there")
        payloads = self.render("y" * 20000)
        for q in payloads:
            self.assertLessEqual(len(q["text"]), nf.SLACK_FALLBACK_MAX)

    def test_golden_fixture(self):
        """Captured payload for a representative skill report (see fixtures/slack/)."""
        here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures", "slack")
        with open(os.path.join(here, "report.md")) as f:
            md = f.read()
        with open(os.path.join(here, "report.payload.json")) as f:
            expected = json.load(f)
        got = nf.slack(md, title="Weekly digest", severity="success")
        for p in got:
            assert_valid_slack_payload(self, p)
        self.assertEqual(got, expected)


if __name__ == "__main__":
    unittest.main(verbosity=2)
