#!/usr/bin/env python3
"""skill_frontmatter - the one SKILL.md frontmatter reader for skill hooks.

ADR-0001 D2 accepted two scoped frontmatter readers (awk in scripts/skill-hooks.sh,
JavaScript in scripts/validate-config.js) instead of taking a YAML dependency. That
only held while the two parsed identically, and holding it meant maintaining the
agreement by hand. This is the single parser #133 replaces them with: the runtime
and the config gate both call it, so a hook the runner honors is by construction a
hook CI accepts, and the agreement stops being a thing anyone has to remember.

Skill frontmatter is untrusted input - a skill directory can be copied in from
anywhere - so parsing goes through `yaml.safe_load` only, never `yaml.load`, and
duplicate keys are refused rather than resolved last-wins the way PyYAML defaults
to. A second `cache:` block silently shadowing the first is exactly the drift this
reader exists to make impossible.

Usage:
  skill_frontmatter.py --records FILE...   TAB records, one per declaration:
                                           pre<TAB>path | post<TAB>path |
                                           cachepath<TAB>path |
                                           cache<TAB>key<TAB>value | bad<TAB>message
  skill_frontmatter.py --json FILE...      a JSON array, one object per file:
                                           {path, pre, post, cache, errors}
  skill_frontmatter.py --key NAME FILE     one frontmatter scalar, _fm-compatible

`-` as a FILE reads the document from stdin, so a caller that already holds the
content (scripts/validate-config.js) does not have to stage a temp file.

Exit codes:
  0 - every file parsed. An invalid declaration is not an exit status: it is a
      `bad` record / an entry in `errors`, so a caller reports every problem in one
      pass instead of stopping at the first.
  2 - usage error
  3 - PyYAML is missing, or --key was given an unreadable file. Loud, because a
      reader that quietly answered "no hooks" would let a skill run with nothing
      installed and still go green - the failure ADR-0001 D4 refuses to allow.
"""

import json
import re
import sys

HOOK_KEYS = ("pre", "post")
CACHE_KEYS = ("paths", "salt", "key-file", "restore-keys")
CACHE_SCALAR_KEYS = ("salt", "key-file", "restore-keys")

# D1: repo-relative script paths only. No inline shell, no arguments, no remote
# URL. Mirrored by HOOK_SCRIPT_RE in scripts/validate-config.js and HOOK_PATTERN in
# scripts/skill-hooks.sh; test_skill_frontmatter.py pins the three against each other.
HOOK_PATH_RE = re.compile(r"^scripts/[a-zA-Z0-9_./-]+\.sh$")
DELIMITER_RE = re.compile(r"^---[ \t]*$")
HOOK_KEY_LINE_RE = re.compile(r"^\s*(pre|post|cache)\s*:")
RECORD_BREAKERS_RE =re.compile(r"[\t\r\n]+")
NOT_A_LIST = "must be a list of script paths (inline [a, b] or block - a)"


class FrontmatterError(Exception):
    """The document cannot be read as frontmatter at all."""


def _strict_loader(yaml):
    """SafeLoader with duplicate mapping keys refused instead of last-wins.

    Dates and numbers stay literal text, as the line readers this replaces passed
    them: `salt: 1.10` must not become `1.1`, nor `salt: 2026-01-01` a date object.
    Booleans keep their type so `_scalar` can still normalise them.
    """

    class StrictLoader(yaml.SafeLoader):
        pass

    text_tags = {
        "tag:yaml.org,2002:timestamp",
        "tag:yaml.org,2002:int",
        "tag:yaml.org,2002:float",
    }
    StrictLoader.yaml_implicit_resolvers = {
        first: [(tag, regexp) for tag, regexp in resolvers if tag not in text_tags]
        for first, resolvers in yaml.SafeLoader.yaml_implicit_resolvers.items()
    }

    def construct_mapping(loader, node, deep=False):
        seen = set()
        for key_node, _value_node in node.value:
            key = loader.construct_object(key_node, deep=True)
            try:
                marker = hash(key)
            except TypeError:
                marker = json.dumps(key, sort_keys=True)
            if marker in seen:
                raise FrontmatterError(
                    "duplicate frontmatter key %r at line %d: PyYAML keeps the last "
                    "one and silently shadows the first"
                    % (key, key_node.start_mark.line + 1)
                )
            seen.add(marker)
        return yaml.SafeLoader.construct_mapping(loader, node, deep)

    StrictLoader.add_constructor(
        yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, construct_mapping
    )
    return StrictLoader


def frontmatter_lines(text):
    """The lines between the leading `---` pair, or None when there is none.

    A blank or whole-line-comment prefix before the opening fence is tolerated, as
    the line readers this replaces tolerated them. Any other content before the
    fence means the document has no frontmatter, so a `---` horizontal rule in the
    body is never mistaken for one - the old readers opened on the first `---`
    wherever it stood.
    """
    body = []
    opened = False
    text = text.lstrip("\ufeff")
    for line in text.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        stripped = line.strip()
        if not opened:
            if not stripped or stripped.startswith("#"):
                continue
            if not DELIMITER_RE.match(line):
                return None
            opened = True
            continue
        if DELIMITER_RE.match(line):
            return body
        body.append(line)
    if opened:
        raise FrontmatterError("frontmatter opens with --- but is never closed")
    return None


def _mentions_hook_key(lines):
    """True when an unparseable document still names a hook key.

    The hook contract only covers `pre`, `post` and `cache`. A skill that declares
    none of them and merely has a YAML slip elsewhere (an unquoted colon in
    `description:`) must not fail as though it declared a hook, so a parse failure
    is reported only when a hook key could be in the document.
    """
    return any(HOOK_KEY_LINE_RE.match(line) for line in lines)


def _scalar(value):
    """Render a YAML scalar as the text the line readers would have produced.

    `restore-keys: true` and `restore-keys: "true"` have to mean the same thing, and
    both used to arrive as the text `true` because the old readers never saw a type.
    Booleans are lower-cased so Python's `True` never reaches a shell `case`.
    """
    if value is None:
        return ""
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, str):
        return value.strip()
    raise FrontmatterError("expected a scalar, found %s" % type(value).__name__)


def _path_problem(value):
    """The D1 shape errors, worded so every caller's existing assertions hold."""
    if "${{" in value:
        return (
            "a hook path cannot carry a GitHub expression: %s "
            "(${{ }} is expanded in the workflow file, not in data)" % value
        )
    if ".." in value:
        return "a hook path cannot traverse the checkout: %s" % value
    if not HOOK_PATH_RE.match(value):
        return (
            "not a repo-owned script path: %s (must match ^scripts/[a-zA-Z0-9_./-]+\\.sh$ "
            "- no inline shell, no arguments, no remote URL)" % value
        )
    return None


def _hook_list(key, value, errors):
    """One of `pre`/`post` as an ordered list of shape-valid paths.

    A path that fails the shape check is reported and dropped, so the caller never
    runs it while its valid siblings still get their turn - the report-everything-
    then-fail shape cmd_check and analyzeSkillHooks already use.
    """
    if value is None:
        return []
    if not isinstance(value, list):
        errors.append("%s: %s" % (key, NOT_A_LIST))
        return []
    out = []
    for item in value:
        if not isinstance(item, str):
            errors.append(
                "%s: every entry must be a script path, found %s"
                % (key, type(item).__name__)
            )
            continue
        path = item.strip()
        if not path:
            continue
        problem = _path_problem(path)
        if problem:
            errors.append(problem)
            continue
        out.append(path)
    return out


def _cache_map(value, paths, attrs, errors):
    """Fold one `cache:` attributes map into the accumulated result (ADR-0001 D2).

    `paths` is a scalar, a block list or a flow list. The callers append every form
    to one newline-joined value, so the distinction the line readers carried is not
    worth preserving here: all three arrive as `cachepath` records.
    """
    if value is None:
        return
    if not isinstance(value, dict):
        errors.append("cache: must be a map of attributes, not an inline value")
        return
    for key in value:
        if key not in CACHE_KEYS:
            errors.append(
                "unknown metadata.cache key: %s (allowed: %s)"
                % (key, ", ".join(CACHE_KEYS))
            )
    raw = value.get("paths")
    if isinstance(raw, list):
        for item in raw:
            try:
                text = _scalar(item)
            except FrontmatterError as exc:
                errors.append("cache paths: %s" % exc)
                continue
            if text:
                paths.append(text)
    elif raw is not None:
        try:
            text = _scalar(raw)
        except FrontmatterError as exc:
            errors.append("cache paths: %s" % exc)
        else:
            if text:
                paths.append(text)
    for key in CACHE_SCALAR_KEYS:
        if key not in value or value[key] is None:
            continue
        try:
            text = _scalar(value[key])
        except FrontmatterError as exc:
            errors.append("metadata.cache %s: %s" % (key, exc))
            continue
        if text:
            attrs[key] = text


def read_document(text):
    """Parse one document into {pre, post, cache, errors, scalars}."""
    errors = []
    cache = {"paths": [], "salt": "", "key-file": "", "restore-keys": ""}
    result = {"pre": [], "post": [], "cache": cache, "errors": errors}
    result["scalars"] = {}

    try:
        lines = frontmatter_lines(text)
    except FrontmatterError as exc:
        errors.append(str(exc))
        return result
    if lines is None:
        return result
    try:
        import yaml
    except ImportError:
        errors.append("PyYAML is required to read skill frontmatter (pip install pyyaml==6.0.2)")
        return result
    try:
        data = yaml.load("\n".join(lines) + "\n", Loader=_strict_loader(yaml))
    except FrontmatterError as exc:
        if _mentions_hook_key(lines):
            errors.append(str(exc))
        return result
    except Exception as exc:  # any YAMLError: fail closed, and name the cause
        if _mentions_hook_key(lines):
            errors.append("frontmatter is not valid YAML: %s" % exc.__class__.__name__)
        return result
    if data is None:
        return result
    if not isinstance(data, dict):
        errors.append("frontmatter must be a mapping, found %s" % type(data).__name__)
        return result

    result["scalars"] = data
    metadata = data.get("metadata")
    if metadata is not None and not isinstance(metadata, dict):
        errors.append("metadata must be a mapping, found %s" % type(metadata).__name__)
        metadata = {}

    # A legacy top-level `pre:` reads the same as `metadata.pre:`; both forms are
    # in the inventory today. Top-level first, then nested, each in document order.
    scopes = [data]
    if metadata:
        scopes.append(metadata)
    for scope in scopes:
        for key in HOOK_KEYS:
            if key in scope:
                result[key] = result[key] + _hook_list(key, scope[key], errors)
        if "cache" in scope:
            _cache_map(scope["cache"], cache["paths"], cache, errors)
    return result


def records_for(result):
    """The TAB record stream scripts/skill-hooks.sh consumes."""
    out = []
    errors = list(result["errors"])

    def safe(label, value):
        if RECORD_BREAKERS_RE.search(value):
            errors.append("%s contains a tab or newline" % label)
            return False
        return True

    for key in HOOK_KEYS:
        out.extend("%s\t%s" % (key, path) for path in result[key] if safe(key, path))
    out.extend(
        "cachepath\t%s" % path
        for path in result["cache"]["paths"]
        if safe("cache paths", path)
    )
    for key in CACHE_SCALAR_KEYS:
        value = result["cache"][key]
        if value and safe("cache %s" % key, value):
            out.append("cache\t%s\t%s" % (key, value))
    out.extend("bad\t%s" % RECORD_BREAKERS_RE.sub(" ", message) for message in errors)
    return out


def scalar_for(result, key):
    """A frontmatter scalar, `_fm`-compatible: top-level first, then metadata."""
    data = result.get("scalars") or {}
    if key in data:
        value = data[key]
    else:
        metadata = data.get("metadata")
        if not isinstance(metadata, dict) or key not in metadata:
            return ""
        value = metadata[key]
    try:
        return _scalar(value)
    except FrontmatterError:
        return ""


def read_path(path):
    if path == "-":
        return read_document(sys.stdin.read())
    try:
        with open(path, "r", encoding="utf-8-sig") as handle:
            text = handle.read()
    except OSError as exc:
        raise FrontmatterError(
            "cannot read %s: %s" % (path, exc.strerror or exc.__class__.__name__)
        )
    except UnicodeDecodeError:
        raise FrontmatterError("%s is not valid UTF-8" % path)
    return read_document(text)


def read_path_safe(path):
    """One unreadable SKILL.md is a finding, not a crash.

    The gate asks for every skill in one call, so a file that cannot be read has to
    come back carrying its own error rather than taking the other ~95 results down
    with it.
    """
    try:
        return read_path(path)
    except FrontmatterError as exc:
        return {
            "pre": [],
            "post": [],
            "cache": {"paths": [], "salt": "", "key-file": "", "restore-keys": ""},
            "errors": [str(exc)],
            "scalars": {},
        }


def main(argv):
    mode = "json"
    key = ""
    paths = []
    args = argv[1:]
    index = 0
    while index < len(args):
        arg = args[index]
        if arg == "--key":
            mode = "key"
            index += 1
            if index >= len(args):
                sys.stderr.write("skill_frontmatter: --key needs a name\n")
                return 2
            key = args[index]
        elif arg in ("--json", "--records"):
            mode = arg[2:]
        elif arg in ("-h", "--help"):
            sys.stdout.write(__doc__)
            return 0
        elif arg == "-":
            paths.append(arg)
        elif arg.startswith("-"):
            sys.stderr.write("skill_frontmatter: unknown option %s\n" % arg)
            return 2
        else:
            paths.append(arg)
        index += 1

    if not paths:
        sys.stderr.write("skill_frontmatter: no SKILL.md given (use - for stdin)\n")
        return 2
    if mode == "key" and not key:
        sys.stderr.write("skill_frontmatter: --key needs a name\n")
        return 2

    try:
        if mode == "key":
            sys.stdout.write(scalar_for(read_path(paths[0]), key) + "\n")
            return 0
        if mode == "records":
            for path in paths:
                sys.stdout.write("".join(r + "\n" for r in records_for(read_path_safe(path))))
            return 0
        payload = []
        for path in paths:
            result = read_path_safe(path)
            payload.append(
                {
                    "path": path,
                    "pre": result["pre"],
                    "post": result["post"],
                    "cache": result["cache"],
                    "errors": result["errors"],
                }
            )
        sys.stdout.write(json.dumps(payload) + "\n")
    except FrontmatterError as exc:
        sys.stderr.write("skill_frontmatter: %s\n" % exc)
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
