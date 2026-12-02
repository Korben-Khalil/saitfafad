from pathlib import Path
from hashlib import sha256
import os
import re
import shutil
import stat
import sys
import tempfile

original = 'f9be093ae1f34c652f13568155226800cfa0d90de08c51bb7db8563eaea67e6f'
patch = b'<style>.masthead .site-contacts { max-width: none; }\n.masthead .site-contacts__address {\n  flex: 0 0 auto;\n  grid-template-columns: max-content;\n  column-gap: 0;\n}\n.masthead .site-contacts__value { white-space: nowrap; }\n@media (min-width: 761px) and (max-width: 840px) {\n  .masthead .masthead-layout {\n    grid-template-columns: minmax(0, 1fr) auto;\n    grid-template-areas: "brand estimate" "contacts contacts" "nav nav";\n  }\n  .masthead .site-contacts {\n    border-inline-start: 0;\n    padding-inline-start: 0;\n    justify-content: space-between;\n  }\n}\n</style>'
marker = b'<style>.cookie-notice[hidden]'

site = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('/srv/fasadstudio-review/site')
articles = site / 'stati'
backup = site.parent / 'articles-hidden-backup'
pages = sorted(path for path in site.rglob('index.html') if articles not in path.parents)
if len(pages) != 17 or not (site/'sitemap.xml').is_file():
    raise SystemExit('Структура каталога отличается от сборки Fasad Studio. Изменений нет.')
if articles.exists() and (backup/'stati').exists():
    raise SystemExit('Найдены две копии раздела. Изменений нет.')
link = re.compile(rb'<a\b(?=[^>]*\bhref="/stati/")[^>]*>(?:(?!</a>)[\s\S])*</a>')
entry = re.compile(rb'<url><loc>https://facadstudio\.pro/stati/</loc></url>')
changes = {}
for path in pages:
    old = path.read_bytes()
    data = old
    if path == site/'ai-vizualizaciya-fasada'/'index.html' and sha256(old).hexdigest() == original:
        data = old.replace(marker, patch + marker, 1)
    data = link.sub(b'', data).replace(b'.section-tiles--footer{grid-template-columns:repeat(8,',
                                      b'.section-tiles--footer{grid-template-columns:repeat(7,')
    if b'href="/stati/"' in data:
        raise SystemExit('Не удалось исключить ссылку. Изменений нет.')
    if data != old:
        changes[path] = data
sitemap = site/'sitemap.xml'
data = sitemap.read_bytes()
updated = entry.sub(b'', data)
if updated != data:
    changes[sitemap] = updated

backup.mkdir(mode=0o700, exist_ok=True)
for path in changes:
    snapshot = backup/'pages'/path.relative_to(site)
    if not snapshot.exists():
        snapshot.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, snapshot)

for path,data in changes.items():
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        temporary = Path(out.name)
        out.write(data)
    try:
        os.chmod(temporary, stat.S_IMODE(path.stat().st_mode))
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)
if articles.is_dir():
    articles.rename(backup/'stati')
print('Раздел «Статьи» скрыт. Резервная копия: ' + str(backup))
