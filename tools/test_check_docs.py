"""check_docs.py on a small repository of its own: whole it passes, and each way to break a link or a
mention is reported at its line."""
from pathlib import Path
import subprocess
import tempfile
import unittest

from check_docs import check

FILES = {
    'README.md': '''# Проект
[Кадр](docs/guide.md#как-рисуется-кадр), [`код`](src/a.gd), [папка](src/), [тут же](#проект)
[![Схема](docs/a.png)](docs/guide.md#%D1%85%D0%B2%D0%BE%D1%81%D1%82) и [по определению][гид]
[снаружи](https://example.com/нет#нет), `[не ссылка](нет.txt)`
```
# Не заголовок
[не ссылка](нет.txt)
```
[гид]: docs/guide.md "Руководство"
''',
    'docs/guide.md': '''# Руководство
## Как рисуется кадр
### Хвост
[Назад](../README.md#проект), [от корня](/src/a.gd), [второй](#хвост-1)
## Шаг 1: `geo_exit` и *луч* ##
[шаг](#шаг-1-geo_exit-и-луч)
### Хвост
''',
    'src/a.gd': '''## See docs/guide.md, «Хвост» for the tail and «Как рисуется
## кадр» for the rest.
var s := "«не раздел»"   # as the README says
''',
    'src/b.py': '''"""The same (docs/guide.md,
«Хвост»)."""
''',
    'docs/a.png': None,
}


class Documents(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        subprocess.run(['git', 'init', '-q', self.root], check=True)
        for name, text in FILES.items():
            path = self.root / name
            path.parent.mkdir(exist_ok=True)
            path.write_bytes(b'\x89PNG' if text is None else text.encode())
        (self.root / 'RULES.md').symlink_to('README.md')
        subprocess.run(['git', '-C', self.root, 'add', '.'], check=True)

    def broken(self):
        return [(f, line) for f, line, what in check(self.root)[0]]

    def replace(self, name, old, new):
        path = self.root / name
        text = path.read_text()
        self.assertIn(old, text)
        path.write_text(text.replace(old, new, 1))

    def test_whole(self):
        # every relative link and every mention above was looked at, and nothing else
        self.assertEqual(check(self.root), ([], 11, 6))

    def test_links(self):
        for name, line, old, new in (
                ('README.md', 2, '#как-рисуется-кадр', '#как-рисуется'),
                ('README.md', 2, '(#проект)', '(#проекты)'),
                ('README.md', 2, '(src/)', '(source/)'),
                ('README.md', 2, '(src/a.gd)', '(src/A.gd)'),            # GitHub minds the case
                ('README.md', 2, '(src/a.gd)', '(src/a.gd#L1)'),         # no telling what the line was
                ('README.md', 2, '(src/a.gd)', '(RULES.md)'),
                ('README.md', 3, 'docs/a.png', 'docs/b.png'),
                ('README.md', 3, '%82)', '%82%D1%8B)'),
                ('README.md', 9, ': docs/guide', ': docs/guides'),
                ('README.md', 9, '[гид]:', '<a href="нет.txt">нет</a>\n[гид]:'),
                ('docs/guide.md', 4, '(../README', '(README'),
                ('docs/guide.md', 4, '#хвост-1', '#хвост-2')):
            with self.subTest(new):
                self.setUp()
                self.replace(name, old, new)
                self.assertEqual(self.broken(), [(name, line)])

    def test_renamed_section(self):
        self.replace('docs/guide.md', '## Как рисуется кадр', '## Как рисуется картинка')
        self.assertEqual(self.broken(), [('README.md', 2), ('src/a.gd', 1)])
        self.setUp()
        # one of the two is left for the comments, but the links' anchors have moved
        self.replace('docs/guide.md', '### Хвост', '### Хвосты')
        self.assertEqual(self.broken(), [('docs/guide.md', 4)])

    def test_deleted_file(self):
        (self.root / 'docs/guide.md').unlink()
        self.assertEqual(self.broken(), [('README.md', 2), ('README.md', 3), ('README.md', 9),
                                         ('src/a.gd', 1), ('src/b.py', 1)])

    def test_new_file_before_git_add(self):
        self.replace('README.md', '(src/)', '(new.md)')
        self.assertEqual(self.broken(), [('README.md', 2)])
        (self.root / 'new.md').write_text('[нет](нет.txt)\n')
        self.assertEqual(self.broken(), [('new.md', 1)])


if __name__ == '__main__':
    unittest.main()
