#!/usr/bin/env python3
"""
notify_format - pure formatting/chunking core for ./notify.

No network, no env, no deps (stdlib only) so it is unit-testable in isolation.
`notify.sh` shells out to this to build per-channel payloads; the channel POSTs
stay in bash.

Channels & limits:
  - telegram : Markdown -> Telegram HTML (parse_mode=HTML), chunks <= 3900; base64 per line
  - discord  : embeds, description <= 4096; one JSON POST body per line
  - slack    : Block Kit rich_text, <= 3000 chars per block, <= 50 blocks per
               message; one JSON POST body per line
  - buzz     : raw Markdown (Buzz renders it natively), chunks <= 15000; base64 per line

Two correctness properties this guarantees and the tests pin:
  1. No chunk exceeds its channel limit.
  2. No chunk ever ends inside an unbalanced ``` code fence - if a split lands
     mid-fence, the open fence is closed and reopened on the next chunk, so every
     chunk renders as valid Markdown on its own.

Telegram note: skills write ordinary Markdown (`**bold**`, `## headings`,
`- bullets`, `| tables |`). Telegram's legacy Markdown parse_mode supports none
of those and 400s on any unbalanced `*`/`_` (which silently drops the whole
message to raw-syntax plaintext). So the telegram() path normalizes Markdown to
Telegram's safe HTML subset (<b>/<i>/<code>/<pre>/<a>/<blockquote>) - deterministic
escaping means the output is always valid and never collapses to plaintext.
Skills should NOT hand-format for Telegram; just write clean Markdown.
"""
import argparse
import base64
import json
import re
import sys

SEVERITY = {
    "info":     {"emoji": "ℹ️",  "color": 0x3498DB},
    "success":  {"emoji": "✅",  "color": 0x2ECC71},
    "warn":     {"emoji": "⚠️",  "color": 0xF1C40F},
    "critical": {"emoji": "🚨",  "color": 0xE74C3C},
}
DEFAULT_SEVERITY = "info"

# Em dash (U+2014) and en dash (U+2013) become a plain hyphen in every message and
# title: the operator never wants either in a notification or feed card, and skill
# templates (or the model writing them) keep slipping them in. Written as escapes
# so editors and dash-rewriting hooks leave this table intact.
_DASHES = str.maketrans({"\u2014": "-", "\u2013": "-"})


def plain_dashes(s):
    """Replace every em dash and en dash in s with '-'."""
    return s.translate(_DASHES) if s else s


def _fence_count(s: str) -> int:
    """Number of ``` fence markers (line-leading) in s."""
    return sum(1 for ln in s.split("\n") if ln.lstrip().startswith("```"))


def _pack(parts, sep, limit):
    """Greedy-pack parts on `sep`, recursing paragraph -> line, hard-split last."""
    out, cur = [], ""
    for p in parts:
        glue = sep if cur else ""
        if len(cur) + len(glue) + len(p) <= limit:
            cur += glue + p
        else:
            if cur:
                out.append(cur)
                cur = ""
            if len(p) > limit and sep == "\n\n":
                out.extend(_pack(p.split("\n"), "\n", limit))
            elif len(p) > limit:
                while len(p) > limit:
                    out.append(p[:limit])
                    p = p[limit:]
                cur = p
            else:
                cur = p
    if cur:
        out.append(cur)
    return out


def _balance_fences(chunks):
    """Close a dangling ``` at a chunk end and reopen at the next chunk's start.

    Keeps each chunk individually valid Markdown. Reserves a little headroom so
    the added fence lines don't push a chunk back over the limit (the caller
    packs to limit-8 to leave room)."""
    out, carry_open = [], False
    for c in chunks:
        if carry_open:
            c = "```\n" + c
        opens = _fence_count(c) % 2 == 1
        if opens:
            c = c + "\n```"
            carry_open = True
        else:
            carry_open = False
        out.append(c)
    return out


def chunk(text: str, limit: int):
    """Split text into <=limit chunks on paragraph/line boundaries, fence-safe."""
    text = text.rstrip("\n")
    if not text:
        return []
    # leave headroom for the "\n```" / "```\n" a fence rebalance may add
    pack_limit = max(1, limit - 8)
    if len(text) <= pack_limit:
        raw = [text]
    else:
        raw = _pack(text.split("\n\n"), "\n\n", pack_limit)
    return _balance_fences(raw)


# ---- Markdown -> Telegram HTML normalizer ---------------------------------
# Telegram's HTML parse_mode supports a small tag set (<b> <i> <u> <s> <code>
# <pre> <a> <blockquote>); everything else must be escaped. We convert ordinary
# Markdown to that subset. It is deterministic and cannot 400 the way legacy
# Markdown does: we only ever emit balanced tags we generate, and every run of
# literal text is HTML-escaped, so the result is always valid Telegram HTML.

def _esc(s):
    """Escape literal text for Telegram HTML (only & < > are special)."""
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


_RE_CODE = re.compile(r"`([^`]+)`")
_RE_LINK = re.compile(r"\[([^\]]+)\]\(([^)\s]+)\)")
_RE_BOLD = re.compile(r"\*\*(.+?)\*\*|__(.+?)__")
_RE_STRIKE = re.compile(r"~~(.+?)~~")
_RE_ITAL_STAR = re.compile(r"\*(?!\s)(.+?)(?<!\s)\*")
_RE_ITAL_UND = re.compile(r"(?<!\w)_(?!\s)(.+?)(?<!\s)_(?!\w)")
_RE_FENCE = re.compile(r"^\s*```(\w*)\s*$")
_RE_HEADING = re.compile(r"^\s{0,3}(#{1,6})\s+(.*)$")
_RE_HR = re.compile(r"^\s*([-*_])\1\1+\s*$")
_RE_QUOTE = re.compile(r"^\s*>\s?")
_RE_BULLET = re.compile(r"^(\s*)[-*+]\s+(.*)$")
_RE_ORDERED = re.compile(r"^(\s*)(\d+)[.)]\s+(.*)$")
_RE_TABLE_SEP = re.compile(r"^\s*\|?[\s:\-|]+\|?\s*$")


def _inline(text):
    """Convert inline Markdown in one line/cell to Telegram HTML."""
    store = []

    def _stash(frag):
        store.append(frag)
        return "\x00%d\x00" % (len(store) - 1)

    # Protect code spans and links first - their contents must not be reprocessed.
    text = _RE_CODE.sub(lambda m: _stash("<code>%s</code>" % _esc(m.group(1))), text)
    text = _RE_LINK.sub(
        lambda m: _stash('<a href="%s">%s</a>' % (_esc(m.group(2)), _esc(m.group(1)))),
        text,
    )
    # Escape remaining literal text; emphasis markers (* _ ~) survive escaping.
    text = _esc(text)
    # Bold before italic so ** is never read as two single-* italics.
    text = _RE_BOLD.sub(lambda m: "<b>%s</b>" % (m.group(1) or m.group(2)), text)
    text = _RE_STRIKE.sub(lambda m: "<s>%s</s>" % m.group(1), text)
    text = _RE_ITAL_STAR.sub(lambda m: "<i>%s</i>" % m.group(1), text)
    text = _RE_ITAL_UND.sub(lambda m: "<i>%s</i>" % m.group(1), text)
    # Restore protected fragments (already valid HTML).
    text = re.sub(r"\x00(\d+)\x00", lambda m: store[int(m.group(1))], text)
    return text


def _split_row(row):
    row = row.strip()
    if row.startswith("|"):
        row = row[1:]
    if row.endswith("|"):
        row = row[:-1]
    return [c.strip() for c in row.split("|")]


def md_to_telegram_html(text):
    """Convert a Markdown string to Telegram's safe HTML subset."""
    lines = text.split("\n")
    out, i, n = [], 0, len(lines)
    while i < n:
        line = lines[i]

        # Fenced code block -> <pre>. Content escaped, inline rules skipped.
        m = _RE_FENCE.match(line)
        if m:
            lang, code, i = m.group(1), [], i + 1
            while i < n and not _RE_FENCE.match(lines[i]):
                code.append(lines[i])
                i += 1
            i += 1  # consume closing fence
            body = _esc("\n".join(code))
            if lang:
                out.append('<pre><code class="language-%s">%s</code></pre>' % (lang, body))
            else:
                out.append("<pre>%s</pre>" % body)
            continue

        # Table: a "| … |" row followed by a "| --- |" separator. Telegram can't
        # render tables - flatten to bold-header + " | "-joined rows.
        if "|" in line and i + 1 < n and "-" in lines[i + 1] and _RE_TABLE_SEP.match(lines[i + 1]):
            out.append(" | ".join("<b>%s</b>" % _inline(c) for c in _split_row(line)))
            i += 2
            while i < n and "|" in lines[i] and lines[i].strip():
                out.append(" | ".join(_inline(c) for c in _split_row(lines[i])))
                i += 1
            continue

        # Heading -> bold line.
        m = _RE_HEADING.match(line)
        if m:
            out.append("<b>%s</b>" % _inline(m.group(2).strip().rstrip("#").strip()))
            i += 1
            continue

        # Horizontal rule.
        if _RE_HR.match(line):
            out.append("---")
            i += 1
            continue

        # Blockquote (consume consecutive > lines).
        if _RE_QUOTE.match(line):
            quote = []
            while i < n and _RE_QUOTE.match(lines[i]):
                quote.append(_inline(_RE_QUOTE.sub("", lines[i])))
                i += 1
            out.append("<blockquote>%s</blockquote>" % "\n".join(quote))
            continue

        # Bullet -> "• " (keep indentation; harmless in HTML mode).
        m = _RE_BULLET.match(line)
        if m:
            out.append("%s• %s" % (m.group(1), _inline(m.group(2))))
            i += 1
            continue

        # Ordered list -> keep the number.
        m = _RE_ORDERED.match(line)
        if m:
            out.append("%s%s. %s" % (m.group(1), m.group(2), _inline(m.group(3))))
            i += 1
            continue

        # Blank line or plain paragraph.
        out.append("" if line.strip() == "" else _inline(line))
        i += 1
    return "\n".join(out)


_HTML_TAG = re.compile(r"(<\/?[A-Za-z][^>]*>)")
_HTML_ENTITY = re.compile(r"&(?:amp|lt|gt|quot);|.", re.DOTALL)


def _html_tag_name(tag):
    m = re.match(r"</?([A-Za-z][A-Za-z0-9-]*)", tag)
    return m.group(1) if m else None


def _chunk_telegram_html(html, limit):
    """Split rendered Telegram HTML without breaking tags or the size limit."""
    # Reserve room for the [i/N] footer added by telegram(). The previous
    # Markdown-first chunker could not account for HTML escaping/tag overhead.
    budget = max(1, limit - 32)
    chunks, current, stack = [], "", []

    def closing():
        return "".join(f"</{name}>" for name, _ in reversed(stack))

    def reopening():
        return "".join(tag for _, tag in stack)

    def flush():
        nonlocal current
        if current:
            chunks.append(current + closing())
            current = reopening()

    def add_text(text):
        nonlocal current
        for unit in _HTML_ENTITY.findall(text):
            if len(current) + len(unit) + len(closing()) > budget:
                flush()
            current += unit

    for token in _HTML_TAG.split(html):
        if not token:
            continue
        if not token.startswith("<"):
            add_text(token)
            continue

        if len(current) + len(token) + len(closing()) > budget:
            flush()
        current += token
        name = _html_tag_name(token)
        if not name or token.endswith("/>"):
            continue
        if token.startswith("</"):
            if stack and stack[-1][0] == name:
                stack.pop()
        else:
            stack.append((name, token))

    if current:
        chunks.append(current + closing())
    return chunks


# ---- per-channel payload builders -----------------------------------------

def telegram(text, title, severity, limit=3900):
    meta = SEVERITY.get(severity, SEVERITY[DEFAULT_SEVERITY])
    body = text
    if title:
        body = "**%s %s**\n\n%s" % (meta["emoji"], title, body)
    # Render first, then split the HTML while preserving balanced tags. The
    # Markdown-first chunker cannot know how much escaping and tag markup will
    # expand a chunk, so it can emit Telegram payloads over the API limit.
    html = md_to_telegram_html(body)
    html_chunks = _chunk_telegram_html(html, limit)
    n = len(html_chunks)
    out = []
    for i, c in enumerate(html_chunks):
        suffix = f"\n\n[{i + 1}/{n}]" if n > 1 else ""
        out.append(c + suffix)
    return out  # list[str] of Telegram HTML


def discord(text, title, severity, limit=4096):
    meta = SEVERITY.get(severity, SEVERITY[DEFAULT_SEVERITY])
    chunks = chunk(text, limit)
    payloads = []
    n = len(chunks)
    for i, c in enumerate(chunks):
        embed = {"description": c, "color": meta["color"]}
        if title and i == 0:
            embed["title"] = f"{meta['emoji']} {title}"
        if n > 1:
            embed["footer"] = {"text": f"{i + 1}/{n}"}
        payloads.append({"embeds": [embed]})
    return payloads  # list[dict]


# ---- Markdown -> Slack Block Kit rich text --------------------------------
# Reference: https://docs.slack.dev/block-kit/formatting-with-rich-text/
#
# Block mapping:
#   # / ## heading     -> `header` block (plain_text, <= 150 chars)
#   ### .. ###### head -> bold line inside a rich_text_section
#   paragraphs         -> rich_text_section (blank lines kept as "\n\n")
#   - / 1. lists       -> rich_text_list; nesting = sibling lists with higher
#                         `indent`, ordered continuations carry `offset`
#   > quote            -> rich_text_quote
#   ``` fence          -> rich_text_preformatted (+ `language` when given)
#   --- rule           -> `divider` block
#   | table |          -> flattened rows (bold header, " | " separators),
#                         the same degradation the Telegram path uses
# Inline: **bold** __bold__ *italic* _italic_ ~~strike~~ `code` [t](url),
# bare http(s) URLs, Slack <url|label>, <@U..> <#C..> <!subteam^S..>,
# <!here|channel|everyone>, and :emoji: shortcodes.
#
# Size limits. The docs give no character limit for rich_text, so each
# rich_text block is packed to `limit` (default 3000, the documented mrkdwn
# section limit) characters of visible text. A message holds at most
# SLACK_MAX_BLOCKS blocks (Slack's per-message block cap) and SLACK_MAX_CHARS
# visible characters (a conservative cap of ours, not a Slack figure); longer
# output becomes several messages, each ending with a "Part i/N" context block.

SLACK_MAX_BLOCKS = 50
SLACK_MAX_CHARS = 12000
SLACK_HEADER_MAX = 150
SLACK_FALLBACK_MAX = 3000

_STYLE_ORDER = ("bold", "italic", "strike", "code")

# Atoms: inline tokens whose contents are never re-read for emphasis.
_RE_SLACK_ATOM = re.compile(
    r"(?P<code>`[^`]+`)"
    r"|(?P<mdlink>\[[^\]]+\]\([^)\s]+\))"
    r"|(?P<angle><(?:@[UW][A-Z0-9]+|#C[A-Z0-9]+|!subteam\^[A-Z0-9]+|![a-z]+|https?://[^>|\s]+|mailto:[^>|\s]+)(?:\|[^>]*)?>)"
    r"|(?P<url>https?://[^\s<>\[\]()]+)"
    r"|(?P<emoji>(?<![\w:]):[a-z0-9_+\-]+:(?![\w:]))"
)
_RE_EMPH = (
    (re.compile(r"\*\*(.+?)\*\*"), "bold"),
    (re.compile(r"__(.+?)__"), "bold"),
    (re.compile(r"~~(.+?)~~"), "strike"),
    (_RE_ITAL_STAR, "italic"),
    (_RE_ITAL_UND, "italic"),
)
_RE_PLACEHOLDER = re.compile(r"\x00(\d+)\x00")
_BROADCASTS = ("here", "channel", "everyone")


def _style_obj(style):
    """Block Kit style object for a frozenset of style names (None when plain)."""
    if not style:
        return None
    return {k: True for k in _STYLE_ORDER if k in style}


def _with_style(el, style):
    """Attach `style` to a leaf element. Code spans carry only `code`."""
    obj = _style_obj(style)
    if obj:
        el["style"] = obj
    return el


def _atom_elements(m, style):
    """Turn one _RE_SLACK_ATOM match into rich text leaf elements."""
    kind, tok = m.lastgroup, m.group(0)
    if kind == "code":
        return [{"type": "text", "text": tok[1:-1], "style": {"code": True}}]
    if kind == "mdlink":
        label, url = re.match(r"\[([^\]]+)\]\(([^)\s]+)\)", tok).groups()
        return [_with_style({"type": "link", "url": url, "text": label}, style)]
    if kind == "url":
        # Trailing sentence punctuation is almost never part of the URL.
        url = tok.rstrip(".,;:!?'\"")
        rest = tok[len(url):]
        out = [_with_style({"type": "link", "url": url}, style)]
        if rest:
            out.append(_with_style({"type": "text", "text": rest}, style))
        return out
    if kind == "emoji":
        return [{"type": "emoji", "name": tok[1:-1]}]
    # Slack angle-bracket reference.
    inner = tok[1:-1]
    target, _, label = inner.partition("|")
    if target.startswith("@"):
        return [{"type": "user", "user_id": target[1:]}]
    if target.startswith("#"):
        return [{"type": "channel", "channel_id": target[1:]}]
    if target.startswith("!subteam^"):
        return [{"type": "usergroup", "usergroup_id": target[len("!subteam^"):]}]
    if target.startswith("!"):
        if target[1:] in _BROADCASTS:
            return [{"type": "broadcast", "range": target[1:]}]
        return [_with_style({"type": "text", "text": tok}, style)]
    link = {"type": "link", "url": target}
    if label:
        link["text"] = label
    return [_with_style(link, style)]


def _emphasis(s, style, atoms, out):
    """Parse emphasis in s (atoms already replaced by placeholders) into out."""
    while s:
        best = None
        for rx, name in _RE_EMPH:
            m = rx.search(s)
            if m and (best is None or m.start() < best[0].start()):
                best = (m, name)
        if best is None:
            _emit_text(s, style, atoms, out)
            return
        m, name = best
        _emit_text(s[:m.start()], style, atoms, out)
        _emphasis(m.group(1), style | {name}, atoms, out)
        s = s[m.end():]


def _emit_text(s, style, atoms, out):
    """Emit plain text, expanding atom placeholders, merging equal-style runs."""
    pos = 0
    for m in _RE_PLACEHOLDER.finditer(s):
        _push_text(s[pos:m.start()], style, out)
        out.extend(_atom_elements(atoms[int(m.group(1))], style))
        pos = m.end()
    _push_text(s[pos:], style, out)


def _push_text(s, style, out):
    if not s:
        return
    obj = _style_obj(style)
    prev = out[-1] if out else None
    if prev and prev["type"] == "text" and prev.get("style") == obj:
        prev["text"] += s
        return
    out.append(_with_style({"type": "text", "text": s}, style))


def slack_inline(text):
    """Convert one run of inline Markdown to a list of rich text leaf elements."""
    atoms = []

    def _stash(m):
        atoms.append(m)
        return "\x00%d\x00" % (len(atoms) - 1)

    protected = _RE_SLACK_ATOM.sub(_stash, text)
    out = []
    _emphasis(protected, frozenset(), atoms, out)
    return out


def _leaf_len(el):
    """Visible length of a leaf element, used for size budgeting."""
    t = el["type"]
    if t == "text":
        return len(el["text"])
    if t == "link":
        return len(el.get("text") or el["url"])
    if t == "emoji":
        return len(el["name"]) + 2
    return 16  # user / channel / usergroup / broadcast render as a short name


def _leaf_plain(el):
    t = el["type"]
    if t == "text":
        return el["text"]
    if t == "link":
        return el.get("text") or el["url"]
    if t == "emoji":
        return ":%s:" % el["name"]
    if t == "user":
        return "<@%s>" % el["user_id"]
    if t == "channel":
        return "<#%s>" % el["channel_id"]
    if t == "usergroup":
        return "<!subteam^%s>" % el["usergroup_id"]
    if t == "broadcast":
        return "<!%s>" % el["range"]
    return ""


def _sub_leaves(sub):
    """All leaf elements of a rich_text sub-element (section/list/quote/pre)."""
    if sub["type"] == "rich_text_list":
        return [leaf for item in sub["elements"] for leaf in item["elements"]]
    return sub["elements"]


def _sub_len(sub):
    return sum(_leaf_len(e) for e in _sub_leaves(sub))


def _block_plain(block):
    """Plain-text rendering of a block, for the notification fallback `text`."""
    if block["type"] == "header":
        return block["text"]["text"]
    if block["type"] != "rich_text":
        return ""
    parts = []
    for sub in block["elements"]:
        if sub["type"] == "rich_text_list":
            for item in sub["elements"]:
                parts.append("- " + "".join(_leaf_plain(e) for e in item["elements"]))
        else:
            parts.append("".join(_leaf_plain(e) for e in sub["elements"]))
    return "\n".join(parts)


def _split_leaves(leaves, budget):
    """Split leaves into runs of <= budget visible chars, splitting long text."""
    runs, cur, size = [], [], 0
    for el in leaves:
        n = _leaf_len(el)
        if el["type"] == "text" and n > budget:
            text = el["text"]
            while text:
                room = budget - size
                if room <= 0:
                    runs.append(cur)
                    cur, size = [], 0
                    continue
                if len(text) <= room:
                    piece = text
                else:
                    # Prefer to break after a newline, then a space.
                    cut = max(text.rfind("\n", 0, room), text.rfind(" ", 0, room))
                    if cut <= 0 and cur:
                        # No break point fits in the space left: start a new run
                        # rather than hard-cutting a word at the end of this one.
                        runs.append(cur)
                        cur, size = [], 0
                        continue
                    piece = text[:cut + 1] if cut > 0 else text[:room]
                part = dict(el, text=piece)
                cur.append(part)
                size += len(piece)
                text = text[len(piece):]
            continue
        if el["type"] == "link" and n > budget:
            el = dict(el, text=(el.get("text") or el["url"])[:budget])
            n = budget
        if size + n > budget and cur:
            runs.append(cur)
            cur, size = [], 0
        cur.append(el)
        size += n
    if cur:
        runs.append(cur)
    return runs


def _split_sub(sub, budget):
    """Split one oversized rich_text sub-element into pieces of <= budget."""
    if _sub_len(sub) <= budget:
        return [sub]
    if sub["type"] == "rich_text_list":
        pieces, cur, size = [], [], 0
        offset = sub.get("offset", 0)

        def _flush():
            nonlocal cur, size, offset
            piece = dict(sub, elements=cur)
            if sub["style"] == "ordered" and offset:
                piece["offset"] = offset
            else:
                piece.pop("offset", None)
            pieces.append(piece)
            offset += len(cur)
            cur, size = [], 0

        for item in sub["elements"]:
            n = sum(_leaf_len(e) for e in item["elements"])
            if cur and size + n > budget:
                _flush()
            if n > budget:
                # One huge item: its text continues across several items.
                for run in _split_leaves(item["elements"], budget):
                    cur.append({"type": "rich_text_section", "elements": run})
                    _flush()
                continue
            cur.append(item)
            size += n
        if cur:
            _flush()
        return pieces
    return [dict(sub, elements=run) for run in _split_leaves(sub["elements"], budget)]


def _list_level(widths, indent):
    """Nesting level for an item indented by `indent` spaces; updates widths."""
    while widths and indent < widths[-1]:
        widths.pop()
    if not widths or indent > widths[-1]:
        widths.append(indent)
    return len(widths) - 1


def _parse_list(lines, i):
    """Parse a run of list lines starting at i into rich_text_list elements."""
    n = len(lines)
    widths, counts, groups = [], {}, []
    while i < n:
        line = lines[i]
        mb, mo = _RE_BULLET.match(line), _RE_ORDERED.match(line)
        if not (mb or mo):
            # A blank line inside a list keeps it going if another item follows.
            if line.strip() == "" and i + 1 < n and (
                    _RE_BULLET.match(lines[i + 1]) or _RE_ORDERED.match(lines[i + 1])):
                i += 1
                continue
            break
        if mb:
            indent, style, text, start = len(mb.group(1).expandtabs(4)), "bullet", mb.group(2), None
        else:
            indent, style, text, start = len(mo.group(1).expandtabs(4)), "ordered", mo.group(3), int(mo.group(2))
        level = _list_level(widths, indent)
        for deeper in [k for k in counts if k > level]:
            del counts[deeper]
        key = (level, style)
        item = {"type": "rich_text_section", "elements": slack_inline(text)}
        if groups and groups[-1]["key"] == key:
            groups[-1]["items"].append(item)
        else:
            prev = counts.get(level)
            if prev is None or prev[0] != style:
                offset = (start - 1) if (style == "ordered" and start and start > 1) else 0
            else:
                offset = prev[1]
            groups.append({"key": key, "items": [item], "offset": offset})
        g = groups[-1]
        counts[level] = (style, g["offset"] + len(g["items"]))
        i += 1
    subs = []
    for g in groups:
        level, style = g["key"]
        sub = {"type": "rich_text_list", "style": style, "indent": level, "elements": g["items"]}
        if style == "ordered" and g["offset"]:
            sub["offset"] = g["offset"]
        subs.append(sub)
    return subs, i


def md_to_slack_nodes(text):
    """Parse Markdown into an ordered list of Block Kit nodes.

    Returns a list of ("block", dict) for standalone blocks (header, divider)
    and ("sub", dict) for rich_text sub-elements, which the caller packs into
    rich_text blocks."""
    lines = text.split("\n")
    nodes, para, i, n = [], [], 0, len(lines)

    def flush_para():
        while para and not para[-1].strip():
            para.pop()
        while para and not para[0].strip():
            para.pop(0)
        if para:
            els = slack_inline("\n".join(para))
            if els:
                nodes.append(("sub", {"type": "rich_text_section", "elements": els}))
        para.clear()

    while i < n:
        line = lines[i]

        m = _RE_FENCE.match(line)
        if m:
            flush_para()
            lang, code, i = m.group(1), [], i + 1
            while i < n and not _RE_FENCE.match(lines[i]):
                code.append(lines[i])
                i += 1
            i += 1
            body = "\n".join(code)
            if body.strip():
                pre = {"type": "rich_text_preformatted",
                       "elements": [{"type": "text", "text": body}]}
                if lang:
                    pre["language"] = lang
                nodes.append(("sub", pre))
            continue

        if "|" in line and i + 1 < n and "-" in lines[i + 1] and _RE_TABLE_SEP.match(lines[i + 1]):
            para.append(" | ".join("**%s**" % c for c in _split_row(line) if c))
            i += 2
            while i < n and "|" in lines[i] and lines[i].strip():
                para.append(" | ".join(_split_row(lines[i])))
                i += 1
            continue

        m = _RE_HEADING.match(line)
        if m:
            heading = m.group(2).strip().rstrip("#").strip()
            if len(m.group(1)) <= 2:
                flush_para()
                plain = "".join(_leaf_plain(e) for e in slack_inline(heading)).strip()
                if plain:
                    nodes.append(("block", {
                        "type": "header",
                        "text": {"type": "plain_text", "text": plain[:SLACK_HEADER_MAX]},
                    }))
            elif heading:
                para.append("**%s**" % heading)
            i += 1
            continue

        if _RE_HR.match(line):
            flush_para()
            nodes.append(("block", {"type": "divider"}))
            i += 1
            continue

        if _RE_QUOTE.match(line):
            flush_para()
            quote = []
            while i < n and _RE_QUOTE.match(lines[i]):
                quote.append(_RE_QUOTE.sub("", lines[i], count=1))
                i += 1
            els = slack_inline("\n".join(quote).strip("\n"))
            if els:
                nodes.append(("sub", {"type": "rich_text_quote", "elements": els}))
            continue

        if _RE_BULLET.match(line) or _RE_ORDERED.match(line):
            flush_para()
            subs, i = _parse_list(lines, i)
            nodes.extend(("sub", s) for s in subs)
            continue

        para.append(line)
        i += 1
    flush_para()
    return nodes


def _pack_blocks(nodes, limit):
    """Pack nodes into blocks: consecutive sub-elements share a rich_text block
    of <= limit visible chars; standalone blocks pass through."""
    blocks, cur, size = [], [], 0

    def flush():
        nonlocal cur, size
        if cur:
            blocks.append({"type": "rich_text", "elements": cur})
        cur, size = [], 0

    for kind, node in nodes:
        if kind == "block":
            flush()
            blocks.append(node)
            continue
        for piece in _split_sub(node, limit):
            n = _sub_len(piece)
            if cur and size + n > limit:
                flush()
            cur.append(piece)
            size += n
    flush()
    return blocks


def _block_len(block):
    if block["type"] == "rich_text":
        return sum(_sub_len(s) for s in block["elements"])
    if block["type"] == "header":
        return len(block["text"]["text"])
    return 0


def slack(text, title, severity, limit=3000):
    """Render Markdown as Slack Block Kit rich text.

    Returns a list of webhook payloads (one per message), each
    {"text": fallback, "blocks": [...]}. Empty input yields []."""
    meta = SEVERITY.get(severity, SEVERITY[DEFAULT_SEVERITY])
    head = []
    if title:
        head.append({
            "type": "header",
            "text": {"type": "plain_text", "text": f"{meta['emoji']} {title}"[:SLACK_HEADER_MAX]},
        })
    body = _pack_blocks(md_to_slack_nodes(text.rstrip("\n")), limit)
    blocks = head + body
    if not blocks:
        return []

    # Split into messages under the block and size caps; keep one block slot
    # free for the "Part i/N" context block.
    messages, cur, size = [], [], 0
    for b in blocks:
        n = _block_len(b)
        if cur and (len(cur) + 1 >= SLACK_MAX_BLOCKS or size + n > SLACK_MAX_CHARS):
            messages.append(cur)
            cur, size = [], 0
        cur.append(b)
        size += n
    messages.append(cur)

    total = len(messages)
    payloads = []
    for idx, msg in enumerate(messages):
        if total > 1:
            msg = msg + [{"type": "context",
                          "elements": [{"type": "mrkdwn", "text": f"Part {idx + 1}/{total}"}]}]
        fallback = "\n".join(p for p in (_block_plain(b) for b in msg) if p).strip()
        payloads.append({
            "text": (fallback or f"{meta['emoji']} {title}")[:SLACK_FALLBACK_MAX],
            "blocks": msg,
        })
    return payloads  # list[dict]


def buzz(text, title, severity, limit=15000):
    # Buzz (Block's Nostr-relay workspace) renders Markdown natively, so unlike the
    # Telegram/Slack paths there is no HTML or Block-Kit transform - just chunk the
    # Markdown fence-safely. `limit` sits well under the relay's 65,536-byte per-message
    # cap and small enough to stay readable in a chat channel. One `buzz messages send`
    # per chunk; the caller base64-decodes each line and pipes it to the CLI's stdin.
    meta = SEVERITY.get(severity, SEVERITY[DEFAULT_SEVERITY])
    body = text
    if title:
        body = "%s **%s**\n\n%s" % (meta["emoji"], title, body)
    # chunk() leaves 8 chars of headroom for the fence rebalance it may add, not
    # for the "[i/N]" footer appended below: that footer is sized from the chunk
    # count, which is only known after chunking, and it grows with the digits of
    # n. So the footer is applied only once the chunks fit with it, and the text
    # is re-chunked with that much less room when they do not - the same
    # reservation telegram() makes up front.
    reserve = 0
    while True:
        chunks = chunk(body, max(1, limit - reserve))
        n = len(chunks)
        footer = len(f"\n\n[{n}/{n}]") if n > 1 else 0
        if not chunks or max(len(c) for c in chunks) + footer <= limit:
            break
        # A footer wider than the whole limit can never fit; stop rather than
        # re-chunk forever. Reserve grows every round, so this terminates.
        grown = max(reserve + 1, footer)
        if grown >= limit:
            break
        reserve = grown
    if n > 1:
        chunks = [c + f"\n\n[{i + 1}/{n}]" for i, c in enumerate(chunks)]
    return chunks  # list[str] of Markdown, one message per chunk


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("channel", choices=["telegram", "discord", "slack", "buzz"])
    ap.add_argument("--title", default="")
    ap.add_argument("--severity", default=DEFAULT_SEVERITY)
    ap.add_argument("--limit", type=int, default=0)
    args = ap.parse_args()
    text = plain_dashes(sys.stdin.read())
    args.title = plain_dashes(args.title)

    if args.channel == "telegram":
        lim = args.limit or 3900
        for c in telegram(text, args.title, args.severity, lim):
            sys.stdout.write(base64.b64encode(c.encode()).decode() + "\n")
    elif args.channel == "discord":
        lim = args.limit or 4096
        for p in discord(text, args.title, args.severity, lim):
            sys.stdout.write(json.dumps(p) + "\n")
    elif args.channel == "slack":
        lim = args.limit or 3000
        for p in slack(text, args.title, args.severity, lim):
            sys.stdout.write(json.dumps(p) + "\n")
    elif args.channel == "buzz":
        lim = args.limit or 15000
        for c in buzz(text, args.title, args.severity, lim):
            sys.stdout.write(base64.b64encode(c.encode()).decode() + "\n")


if __name__ == "__main__":
    main()
