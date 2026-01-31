import re
from pathlib import Path

docs = list(Path('docs').glob('*.md'))
anchor_pattern = re.compile(r"\{#([^}]+)\}")
link_pattern = re.compile(r"\]\(#([^\)]+)\)")
file_link_pattern = re.compile(r"\]\(([^)]+)\)")

anchors = set()
for p in docs:
    text = p.read_text(encoding='utf-8')
    for m in anchor_pattern.findall(text):
        anchors.add(m)

missing = []
missing_external = []
for p in docs:
    text = p.read_text(encoding='utf-8')
    # intra-doc links like ](#anchor)
    for m in link_pattern.findall(text):
        if m not in anchors:
            missing.append((str(p), m))
    # file links with anchors like ](other.md#anchor)
    for m in file_link_pattern.findall(text):
        if '#' in m:
            parts = m.split('#')
            path = parts[0]
            anchor = parts[1]
            target = Path('docs') / path
            if not target.exists():
                missing_external.append((str(p), m, 'file_missing'))
            else:
                targ_text = target.read_text(encoding='utf-8')
                if f"{{#{anchor}}}" not in targ_text:
                    missing_external.append((str(p), m, 'anchor_missing'))

print('Checked', len(docs), 'markdown files.')
if not missing and not missing_external:
    print('No missing intra-doc anchors found.')
else:
    if missing:
        print('\nMissing intra-doc anchors (link source file, anchor):')
        for s,a in missing:
            print(f'- {s}: #{a}')
    if missing_external:
        print('\nMissing file/anchor links:')
        for s,m,reason in missing_external:
            print(f'- {s}: {m} ({reason})')

# Exit status for CI: exit 0 even if missing; user will be shown results
