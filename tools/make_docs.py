"""Make PDFs of the documentation, for a release.

    python3 tools/make_docs.py OUTPUT_DIR

Converts the READMEs and docs of this repository and of its ROCKET88 and jt51
submodules (Markdown) to PDFs in OUTPUT_DIR, keeping their paths
(OUTPUT_DIR/sdk/README.pdf, OUTPUT_DIR/rtl/rocket88/doc/add.pdf, ...), and
copies the PDFs that the submodules already have. Images are embedded. A link
to another file (another document or a source file) goes to that file on
GitHub, at the commit being documented, since a PDF can't keep a relative
link; a link to a heading in the same document stays in the PDF.

Needs the Python package markdown and Google Chrome (to print the PDFs).
"""
import os
import re
import subprocess
import sys
import tempfile

import markdown

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

# The repositories: their directory here and on GitHub
REPOS = [
    ("rtl/rocket88", "SlithyMatt/rocket88"),
    ("rtl/jt51", "jotego/jt51"),
    ("", "SlithyMatt/misterocket"),
]

# The documents (Markdown) and the PDFs to copy as they are
DOCS = [
    "README.md", "docs/ARCHITECTURE.md", "docs/IO.md", "sdk/README.md", "emu/README.md",
    "examples/klondike/README.md",
    "rtl/rocket88/README.md", "rtl/rocket88/tools/r88asm/README.md",
    "rtl/rocket88/verilog/system/README.md",
    "rtl/jt51/README.md",
]
DOC_DIRS = ["rtl/rocket88/doc"]
PDFS = ["rtl/jt51/doc/jt51 datasheet.pdf"]

CSS = """
body { font-family: -apple-system, Helvetica, Arial, sans-serif; font-size: 10.5pt; line-height: 1.45;
       color: #222; max-width: 100%; }
h1 { font-size: 20pt; border-bottom: 1px solid #ccc; padding-bottom: 4px; }
h2 { font-size: 15pt; border-bottom: 1px solid #ddd; padding-bottom: 3px; margin-top: 1.4em; }
h3 { font-size: 12.5pt; margin-top: 1.2em; }
code { font-family: Menlo, Consolas, monospace; font-size: 9pt; background: #f3f3f3; padding: 0 2px; }
pre { background: #f5f5f5; border: 1px solid #ddd; padding: 6px 8px; overflow-x: hidden;
      white-space: pre-wrap; word-break: break-all; }
pre code { background: none; padding: 0; }
table { border-collapse: collapse; margin: 0.6em 0; font-size: 9.5pt; }
th, td { border: 1px solid #ccc; padding: 3px 6px; vertical-align: top; }
th { background: #f0f0f0; }
img { max-width: 100%; }
a { color: #0550ae; text-decoration: none; }
.source { color: #777; font-size: 8.5pt; margin-bottom: 1.2em; }
@page { margin: 16mm 14mm; }
"""


def git_head(path):
    return subprocess.run(["git", "-C", os.path.join(ROOT, path), "rev-parse", "HEAD"],
                          capture_output=True, text=True, check=True).stdout.strip()


def repo_of(path):
    """(repository directory, GitHub name) for a file's repository-relative path."""
    for d, name in REPOS:
        if d == "" or path == d or path.startswith(d + "/"):
            return d, name
    raise ValueError(path)


def github_url(path, heads):
    """A file's URL on GitHub, at the commit being documented."""
    d, name = repo_of(path)
    rel = path[len(d) + 1:] if d else path
    return "https://github.com/%s/blob/%s/%s" % (name, heads[d], rel)


def convert(src, out_dir, heads, tmp):
    """One Markdown file -> PDF."""
    path = os.path.join(ROOT, src)
    src_dir = os.path.dirname(src)
    text = open(path, encoding="utf-8").read()
    html = markdown.markdown(text, extensions=["tables", "fenced_code", "toc", "sane_lists"])

    def link(m):
        attr, quote, url = m.group(1), m.group(2), m.group(3)
        if re.match(r"^[a-z]+:", url) or url.startswith("#"):
            return m.group(0)
        target, _, frag = url.partition("#")
        full = os.path.normpath(os.path.join(src_dir, target)) if target else src
        if attr == "src":           # an image: embed it from here
            return '%s=%s%s%s' % (attr, quote, "file://" + os.path.join(ROOT, full), quote)
        if full.startswith(".."):   # outside the repository: leave it
            return m.group(0)
        if os.path.isdir(os.path.join(ROOT, full)):
            u = github_url(full, heads).replace("/blob/", "/tree/", 1)
        else:
            u = github_url(full, heads)
        return '%s=%s%s%s' % (attr, quote, u + ("#" + frag if frag else ""), quote)

    html = re.sub(r'(href|src)=(["\'])([^"\']*)\2', link, html)
    title = re.search(r"<h1[^>]*>(.*?)</h1>", html)
    title = re.sub("<[^>]+>", "", title.group(1)) if title else os.path.basename(src)
    page = ('<!doctype html><html><head><meta charset="utf-8"><title>%s</title><style>%s</style>'
            '</head><body><div class="source">%s &middot; <a href="%s">%s</a></div>%s</body></html>'
            % (title, CSS, src, github_url(src, heads), github_url(src, heads), html))
    html_path = os.path.join(tmp, src.replace("/", "__") + ".html")
    open(html_path, "w", encoding="utf-8").write(page)
    pdf = os.path.join(out_dir, os.path.splitext(src)[0] + ".pdf")
    os.makedirs(os.path.dirname(pdf), exist_ok=True)
    subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--no-pdf-header-footer",
                    "--allow-file-access-from-files", "--print-to-pdf=" + pdf, "file://" + html_path],
                   capture_output=True, check=True)
    if not os.path.exists(pdf):
        sys.exit("no PDF made for " + src)
    return pdf


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: python3 tools/make_docs.py OUTPUT_DIR")
    out_dir = os.path.abspath(sys.argv[1])
    heads = {d: git_head(d) for d, _ in REPOS}
    docs = list(DOCS)
    for d in DOC_DIRS:
        docs += sorted(os.path.join(d, f) for f in os.listdir(os.path.join(ROOT, d)) if f.endswith(".md"))
    with tempfile.TemporaryDirectory() as tmp:
        for src in docs:
            pdf = convert(src, out_dir, heads, tmp)
            print("  " + os.path.relpath(pdf, out_dir))
    for src in PDFS:
        dst = os.path.join(out_dir, src)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        with open(os.path.join(ROOT, src), "rb") as f, open(dst, "wb") as g:
            g.write(f.read())
        print("  " + src + " (copied)")


if __name__ == "__main__":
    main()
