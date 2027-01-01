"""Whether the documents hold together: every relative link and anchor in Markdown leads somewhere,
and so does every document and section a comment names, as in docs/geometry.md, «Фовеация».
   python3 tools/check_docs.py [tree]     (default: the tree this file is in)
A line per broken one and exit status 1. Addresses outside the repository are not visited.

CI runs it on a bare machine on every push, docs-only ones too, so only the standard library.
Link checkers (lychee, markdownlint) don't read comments, and accept a link to a symlink, where
GitHub shows its target's path in place of the text. What is not understood here (an HTML anchor,
a heading underlined with ===, a link to a line of code) fails rather than passes unchecked.
"""
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys
import unicodedata
from urllib.parse import unquote

FENCE = re.compile(r'^[ \t]*(`{3,}|~{3,}).*?(?:^[ \t]*\1[`~]*[ \t]*$|\Z)', re.M | re.S)
CODE = re.compile(r'(?<!`)(`+)(?!`)(?:(?!\n\s*\n).)+?(?<!`)\1(?!`)', re.S)
HEADING = re.compile(r'^ {0,3}#{1,6}[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$', re.M)
# the target alone: a link's text may hold another link (an image that leads somewhere)
LINK = re.compile(r'\]\(\s*<?([^)\s>]+)|^ {0,3}\[(?!\^)[^\]]+\]:\s*<?([^\s>]+)|\b(?:href|src)="([^"]+)"', re.M)
TEST = 'tools/test_check_docs.py'     # the documents it names are made up
EXTERNAL = re.compile(r'[a-z][a-z0-9+.-]*:|//', re.I)
SECTION = re.compile(r'«([^»]+)»')
# a line's end inside a comment or a docstring, with the next line's comment mark
WRAP = re.compile(r'[ \t]*\n[ \t]*(?://+|#+)?[ \t]*')
DOCUMENT = re.compile(r'(?<![\w/.:-])(?:(?:[\w.-]+/)*[\w-]+\.md\b|README\b)')
# a document's sections: those quoted before the sentence ends or another document is named
SENTENCE = re.compile(r'\n|\.(?=\s|$)')


def blank(match):
    """Spaces in its place, so that offsets still give the line."""
    return re.sub(r'[^\n]', ' ', match[0])


def unwrap(match):
    # an empty line stays: it ends the sentence
    return match[0] if match.string[match.end():match.end() + 1] == '\n' else ' ' * len(match[0])


def headings(text):
    """Titles as they read, and their anchors as GitHub makes them."""
    titles, anchors = set(), {}
    for title in HEADING.findall(FENCE.sub(blank, text)):
        title = re.sub(r'!?\[([^\]]*)\]\([^)]*\)', r'\1', title).replace('`', '').replace('*', '')
        titles.add(' '.join(title.split()))
        kept = (c for c in title.lower() if c in ' -' or unicodedata.category(c) in ('Nd', 'Pc')
                or unicodedata.category(c)[0] in 'LM')
        anchor = base = ''.join(kept).replace(' ', '-')
        while anchor in anchors:
            anchors[base] += 1
            anchor = f'{base}-{anchors[base]}'
        anchors[anchor] = 0
    return titles, anchors


def check(root):
    """The broken ones as (file, line, what is wrong), and how many links and mentions there are."""
    listed = subprocess.run(['git', '-C', root, 'ls-files', '-z', '--cached', '--others', '--exclude-standard'],
                            stdout=subprocess.PIPE, check=True).stdout.decode().split('\0')
    files = sorted({f for f in listed if f and os.path.lexists(root / f)})
    known = set(files).union(*(map(str, PurePosixPath(f).parents) for f in files))
    texts = {}
    for f in files:
        if f != TEST and (root / f).is_file() and not (root / f).is_symlink():
            try:
                texts[f] = (root / f).read_text(encoding='utf-8')
            except UnicodeDecodeError:
                pass        # an image
    sections = {f: headings(text) for f, text in texts.items() if f.endswith('.md')}
    broken, links, mentions = [], 0, 0

    for f, text in texts.items():
        def fail(offset, what):
            broken.append((f, text.count('\n', 0, offset) + 1, what))

        if f in sections:
            for m in LINK.finditer(CODE.sub(blank, FENCE.sub(blank, text))):
                target = m[m.lastindex]
                if EXTERNAL.match(target):
                    continue
                links += 1
                path, _, anchor = unquote(target).partition('#')
                base = '' if path.startswith('/') else os.path.dirname(f)
                path = os.path.normpath(os.path.join(base, path.lstrip('/'))) if path else f
                link = next((p for p in (path, *map(str, PurePosixPath(path).parents)) if (root / p).is_symlink()), None)
                if link:
                    fail(m.start(), f'{target}: {link} is a symlink, link to {os.readlink(root / link)}')
                elif path not in known:
                    fail(m.start(), f'{target}: no {path}')
                elif anchor and anchor not in sections.get(path, ((), ()))[1]:
                    fail(m.start(), f'{target}: no such section in {path}')
            continue
        flat = WRAP.sub(unwrap, text)
        named = list(DOCUMENT.finditer(flat))
        for m, after in zip(named, [*(n.start() for n in named[1:]), len(flat)]):
            mentions += 1
            name = m[0] if m[0].endswith('.md') else m[0] + '.md'
            path = next((p for p in (name, os.path.normpath(os.path.join(os.path.dirname(f), name))) if p in known), None)
            if not path:
                fail(m.start(), f'no {name}')
                continue
            path = os.path.relpath((root / path).resolve(), root.resolve())
            end = SENTENCE.search(flat, m.end(), after)
            for s in SECTION.finditer(flat, m.end(), end.start() if end else after):
                mentions += 1
                title = ' '.join(s[1].split())
                if title not in sections[path][0]:
                    fail(s.start(), f'no section «{title}» in {path}')
    return broken, links, mentions


if __name__ == '__main__':
    broken, links, mentions = check(Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]))
    for f, line, what in broken:
        print(f'FAIL {f}:{line}: {what}')
    print(f'{links} links between documents and {mentions} mentions in code, {len(broken)} broken')
    sys.exit(bool(broken))
