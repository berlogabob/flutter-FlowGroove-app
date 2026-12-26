#!/usr/bin/env python3
"""Check a Hugo build without a browser; report pre-existing draft links separately."""
import json
import re
import subprocess
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit

root = Path(sys.argv[1] if len(sys.argv) > 1 else '/tmp/theme-public')
base = sys.argv[2] if len(sys.argv) > 2 else 'https://flowgroove.app/'
base_url = urlsplit(base)
site = Path(__file__).resolve().parents[1]

class Document(HTMLParser):
    def __init__(self, text):
        super().__init__()
        self.elements = []
        self.feed(text)

    def handle_starttag(self, tag, attrs):
        self.elements.append((tag, dict(attrs)))

missing = {}
errors = []
for file in root.rglob('*.html'):
    text = file.read_text()
    document = Document(text)
    relative = file.relative_to(root).as_posix()
    url = urljoin(base, relative)
    assert 'fonts.googleapis' not in text, file
    for tag, attrs in document.elements:
        for key in ('href', 'src'):
            if key not in attrs:
                continue
            reference = attrs[key]
            target = urlsplit(urljoin(url, reference))
            if target.scheme not in ('http', 'https') or target.netloc != base_url.netloc:
                continue
            target_path = target.path or '/'
            if not target_path.startswith(base_url.path):
                errors.append(f'{relative}: escaped base path: {reference}')
                continue
            path = root / unquote(target_path[len(base_url.path):])
            if not (path.is_file() or (path / 'index.html').is_file()):
                missing.setdefault(target.path, set()).add(relative)
            if reference.startswith('/') and (key == 'src' or tag == 'link' and attrs.get('rel') in ('stylesheet', 'icon', 'apple-touch-icon')):
                errors.append(f'{relative}: root-absolute asset: {reference}')

# llms.txt is plain text, so the loop above does not see its links.
for link in re.findall(r'\((' + re.escape(base) + r'[^)]*)\)', (root / 'llms.txt').read_text()):
    if not (root / urlsplit(link).path[len(base_url.path):] / 'index.html').is_file():
        errors.append(f'llms.txt: dead link: {link}')
# The app opens the invite screen only on /join; /main/join-band is a login page for a new visitor.
if '/#/main/join-band' in (root / 'join/index.html').read_text():
    errors.append('join/index.html: does not forward to the invite screen')
for file in (*root.rglob('*.html'), root / 'index.xml'):
    if re.search(r'\b0001-01-01|Jan 0001', file.read_text()):
        errors.append(f'{file.relative_to(root)}: a date of the year 1')

# Nothing is requested from the statistics services before the visitor says "Yes".
consent_harness = """
const assert = require('node:assert/strict');
const vm = require('node:vm');
const scripts = JSON.parse(require('node:fs').readFileSync(0, 'utf8'));
for (const [saved, answer, expected] of [[null, null, 0], [null, 'No', 0], [null, 'Yes', 2], ['no', null, 0], ['yes', null, 2]]) {
  const added = [], buttons = {}, ready = [];
  const node = () => ({ setAttribute() {}, remove() {}, addEventListener(n, f) { this.click = f; },
    appendChild(child) { if (child.src) added.push(child.src); if (child.textContent) buttons[child.textContent] = child; } });
  const document = { cookie: '', head: node(), body: node(), createElement: node,
    querySelector: () => null, addEventListener: (name, f) => ready.push(f) };
  const context = vm.createContext({ document, location: { hostname: 'flowgroove.app', reload() {} },
    localStorage: { getItem: () => saved, setItem() {} } });
  context.window = context;
  scripts.forEach(script => vm.runInContext(script, context));
  ready.forEach(f => f());
  if (saved) assert(!buttons.Yes, 'asked again');
  if (answer) buttons[answer].click();
  assert.equal(added.length, expected, `saved ${saved}, answer ${answer}: ${added}`);
}
"""
trackers = ('googletagmanager.com', 'google-analytics.com', 'clarity.ms')
gates = []
for file in root.rglob('*.html'):
    text = file.read_text()
    for tag, attrs in Document(text).elements:
        assert not any(host in (attrs.get('src') or '') for host in trackers), (file, attrs)
    for script in re.findall(r'<script(?:\s[^>]*)?>(.*?)</script>', text, re.S):
        if any(host in script for host in trackers):
            assert 'fg-consent' in script, f'{file}: tracker outside the consent gate'
            if file == root / 'index.html' or file == root / 'privacy/index.html':
                gates.append((file, script))
for page in ('index.html', 'privacy/index.html'):
    found = [script for file, script in gates if file == root / page]
    assert found, f'{page}: no consent gate'
    subprocess.run(['node', '-e', consent_harness], input=json.dumps(found), text=True, check=True)
print('PASS: no statistics request before "Yes".')

# Check full theme pages, excluding deliberate alias redirects and in-app embeds.
full_pages = []
for name in ('', 'privacy/', 'terms/', 'blog/', 'wiki/', 'faq/', 'about/', 'roadmap/', 'support/', 'delete-account/'):
    full_pages.append(root / name / 'index.html')
full_pages.append(root / '404.html')
if (root / 'tinylaunch/index.html').exists():
    full_pages.append(root / 'tinylaunch/index.html')
full_pages.extend(root.glob('blog/*/index.html'))
full_pages.extend(root.glob('wiki/*/index.html'))
for file in full_pages:
    text = file.read_text()
    elements = Document(text).elements
    assert any(t == 'header' and 'topbar' in a.get('class', '') for t, a in elements), file
    assert any(t == 'footer' and 'footer' in a.get('class', '') for t, a in elements), file
    assert any(t == 'link' and a.get('rel') == 'canonical' for t, a in elements), file
    assert any(t == 'meta' and a.get('name') == 'color-scheme' and a.get('content') == 'light dark' for t, a in elements), file
    assert 'G-T6YBX0M53W' in text and 'w8h5eswdua' in text, file
    assert 'fg-theme' in text and text.index('fg-theme') < text.index('rel=stylesheet'), file
    assert any(t == 'button' and a.get('aria-label') == 'Dark mode' for t, a in elements), file
    assert any(t == 'html' and a.get('data-theme') == 'light' for t, a in elements), file

assert (root / 'blog/index.html').read_text().count('class=post-card') <= 6
assert (root / 'wiki/page/2/index.html').exists(), 'Pagination not built'
assert '404' in (root / '404.html').read_text(), 'Missing error document body'
for file in root.rglob('*.css'):
    css = file.read_text()
    assert 'fonts.googleapis' not in css, file
    for font in re.findall(r'url\([\'"]?([^\)\'\"]+\.woff2)[\'"]?\)', css):
        target = urlsplit(urljoin(urljoin(base, file.relative_to(root).as_posix()), font))
        assert target.netloc == base_url.netloc, font
        assert (root / target.path[len(base_url.path):]).is_file(), font

# Every known missing production link must point to an explicitly unpublished post.
drafts = set()
for file in (site / 'content/blog').glob('*.md'):
    source = file.read_text()
    if re.search(r'^draft:\s*true\s*$', source, re.M):
        slug = re.search(r'^slug:\s*[\'"]?([^\n\'\"]+)', source, re.M)
        drafts.add(base_url.path + 'blog/' + (slug.group(1).strip() if slug else file.stem) + '/')
for target, sources in sorted(missing.items()):
    if target not in drafts:
        errors.append(f'{target}: unresolved link from {", ".join(sorted(sources))}')
if missing:
    print(f'OPEN ISSUE: {len(missing)} existing draft-post URLs are linked from published content.')
    for target in sorted(missing):
        print(' ', target)
for issue in errors:
    print('ERROR:', issue)
assert not errors, f'{len(errors)} link/asset errors'
print(f'PASS: {len(full_pages)} full pages, theme head/chrome/analytics, local fonts, asset URLs, pagination; all non-draft links resolve.')

# The light and dark text palette must satisfy AA, including code and hardware buttons.
def luminance(hex_color):
    values = [int(hex_color[i:i+2], 16) / 255 for i in (1, 3, 5)]
    linear = [v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4 for v in values]
    return sum(v * w for v, w in zip(linear, (.2126, .7152, .0722)))

source_css = (site / 'themes/flowgroove/assets/css/fg.css').read_text()
def variables(selector):
    blocks = re.findall(re.escape(selector) + r'\{([^}]+)\}', source_css)
    return dict(re.findall(r'(--[a-z-]+):([^;]+)', ';'.join(blocks)))
light = variables(':root')
dark = light | variables('html[data-theme=dark]')
palettes = [(name, [palette[key] for key in ('--paper', '--screen')],
             [palette[key] for key in ('--ink', '--muted', '--link')])
            for name, palette in (('light', light), ('dark', dark))]
ratios = []
for theme, backgrounds, foregrounds in palettes:
    for bg in backgrounds:
        for fg in foregrounds:
            values = sorted((luminance(bg), luminance(fg)))
            ratio = (values[1] + .05) / (values[0] + .05)
            assert ratio >= 4.5, (theme, bg, fg, ratio)
            ratios.append(ratio)
for fg, bg in (('#1e1e1c', '#ceccc2'), ('#f0eee6', '#40403b'), ('#0a0a09', '#df461c')):
    values = sorted((luminance(bg), luminance(fg)))
    ratio = (values[1] + .05) / (values[0] + .05)
    assert ratio >= 4.5, (bg, fg, ratio)
    ratios.append(ratio)
print(f'PASS: palette contrast, minimum {min(ratios):.2f}:1.')
