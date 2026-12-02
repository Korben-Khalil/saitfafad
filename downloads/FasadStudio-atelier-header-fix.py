from hashlib import sha256
from pathlib import Path
import os
import shutil
import stat
import sys
import tempfile

site = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('/srv/fasadstudio-review/site')
page = site / 'ai-vizualizaciya-fasada' / 'index.html'
data = page.read_bytes()
digest = sha256(data).hexdigest()
original = 'f9be093ae1f34c652f13568155226800cfa0d90de08c51bb7db8563eaea67e6f'
updated = '5b95b6835c56ea73603d769261f8158297763ec735953b83ad23d639c042b567'
if digest == updated:
    raise SystemExit('Правка уже установлена.')
if digest != original:
    raise SystemExit('Файл AI-ателье отличается от проверенной версии. Изменений нет.')
patch = b'<style>.masthead .site-contacts { max-width: none; }\n.masthead .site-contacts__address {\n  flex: 0 0 auto;\n  grid-template-columns: max-content;\n  column-gap: 0;\n}\n.masthead .site-contacts__value { white-space: nowrap; }\n@media (min-width: 761px) and (max-width: 840px) {\n  .masthead .masthead-layout {\n    grid-template-columns: minmax(0, 1fr) auto;\n    grid-template-areas: "brand estimate" "contacts contacts" "nav nav";\n  }\n  .masthead .site-contacts {\n    border-inline-start: 0;\n    padding-inline-start: 0;\n    justify-content: space-between;\n  }\n}\n</style>'
marker = b'<style>.cookie-notice[hidden]'
result = data.replace(marker, patch + marker, 1)
if sha256(result).hexdigest() != updated:
    raise SystemExit('Контрольная сумма результата не совпала. Изменений нет.')
backup = site.parent / 'atelier-index.pre-header-fix.html'
if backup.exists():
    if sha256(backup.read_bytes()).hexdigest() != original:
        raise SystemExit('Резервная копия отличается от проверенной версии. Изменений нет.')
else:
    with backup.open('xb') as f:
        f.write(data)
    shutil.copystat(page, backup)
with tempfile.NamedTemporaryFile(dir=page.parent, delete=False) as f:
    temp = Path(f.name)
    f.write(result)
try:
    os.chmod(temp, stat.S_IMODE(page.stat().st_mode))
    os.replace(temp, page)
finally:
    temp.unlink(missing_ok=True)
print('Шапка AI-ателье обновлена. Резервная копия: ' + str(backup))
