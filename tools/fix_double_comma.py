import re
from pathlib import Path

for p in sorted(Path('website/assets/js/i18n').glob('*.js')):
    t = p.read_text(encoding='utf-8')
    n1 = t.count(',,')
    t = t.replace(',,', ',')
    t = re.sub(r',(\s*\};)', r'\1', t)
    p.write_text(t, encoding='utf-8')
    print(p.name, 'double-comma fixes:', n1)
