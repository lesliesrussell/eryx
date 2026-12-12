"""Stage the static site, adding repository links when run in GitHub Actions."""

from html import escape
import os
from pathlib import Path
import shlex
import shutil
import sys

root = Path(__file__).resolve().parents[1]
destination = Path(sys.argv[1])
shutil.copytree(root / "site", destination)
index = destination / "index.html"
page = index.read_text(encoding="utf-8")
repository_url = os.environ.get("REPOSITORY_URL")
if repository_url:
    link = escape(repository_url, quote=True)
    clone = f"git clone {shlex.quote(repository_url + '.git')}"
    enter = "cd " + shlex.quote(os.environ["REPOSITORY_NAME"])
    page = page.replace('href="#quickstart" data-source>Quick start',
                        f'href="{link}" data-source>View on GitHub')
    page = page.replace('href="#quickstart" data-docs>Quick start',
                        f'href="{link}/blob/HEAD/docs/INDEX.md" data-docs>Documentation')
    page = page.replace("From a local checkout", "Clone and launch")
    page = page.replace('<code id="launch-code">', f'<code id="launch-code">{escape(clone)}\n{escape(enter)}\n')

pages_url = os.environ.get("PAGES_URL")
if pages_url:
    url = escape(pages_url.rstrip("/") + "/", quote=True)
    page = page.replace('  <meta property="og:type" content="website">',
        f'  <meta property="og:type" content="website">\n'
        f'  <meta property="og:url" content="{url}">\n'
        f'  <meta property="og:image" content="{url}assets/landscape.webp">\n'
        f'  <link rel="canonical" href="{url}">')

index.write_text(page, encoding="utf-8")
