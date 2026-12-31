#!/usr/bin/env python3
"""Bundle the guide as a single offline document for app resources and Files."""
from pathlib import Path
import re
from base64 import b64encode
base = Path(__file__).resolve().parent.parent
docs = base/'Docs'
html = (docs/'Guide.html').read_text()
def inline(found):
    path = docs/found[1]
    data = path.read_bytes()
    assert data.startswith(b'\x89PNG\r\n\x1a\n')
    return 'src="data:image/png;base64,'+b64encode(data).decode('ascii')+'"'
html, count = re.subn(r'src="(Images/[\w-]+\.png)"',inline,html)
assert count == 16 and 'src="Images/' not in html
assert all('id="'+anchor+'"' in html for anchor in re.findall('href="#(.*?)"',html))
out = base/'dist'
out.mkdir(exist_ok=True)
(out/'须臾使用指南.html').write_text(html)
print("Guide OK",count,"images")
