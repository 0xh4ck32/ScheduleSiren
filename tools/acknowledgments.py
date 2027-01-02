#!/usr/bin/env python3
"""Writes Reporting/Acknowledgments.txt: the licenses of Sentry, the only
library in the apps, and of the code inside it. Those licenses ask for their
text in every copy of the app. Run it after changing Sentry's version in
project.yml; a Mac unit test fails until then.

Usage: tools/acknowledgments.py
"""
import pathlib, re, urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
VERSION = re.search(r"getsentry/sentry-cocoa\s+exactVersion: (\S+)", (ROOT / "project.yml").read_text())[1]
RULE = "---"


def fetch(path):
    url = f"https://raw.githubusercontent.com/getsentry/sentry-cocoa/{VERSION}/{path}"
    with urllib.request.urlopen(url, timeout=30) as answer:
        return answer.read().decode()


def header_comment(source):
    """The license at the top of a C file, without the comment marks."""
    lines = re.search(r"/\*\n(.*?)\*/", source, re.S)[1].splitlines()
    return "\n".join(re.sub(r"^ \* ?", "", line) for line in lines)


def plain(markdown):
    """No Markdown marks, and no line breaks inside a paragraph, so that the
    text fits every width."""
    text = re.sub(r"^```.*$|<br>|\\$|\*\*", "", markdown, flags=re.M)
    text = re.sub(r"^#+ (Scope)$", "", text, flags=re.M)
    text = re.sub(r"^#+ ", "", text, flags=re.M).replace("`", "")
    lines = []
    for line in text.splitlines():
        line = line.strip()
        starts = re.match(r"\* |\d+\. |\([a-z]\) |Copyright|(Source|License|Copyright):|All rights reserved", line)
        if line and lines and lines[-1] and not starts and line != RULE and lines[-1] != RULE:
            lines[-1] += " " + line
        else:
            lines.append(line)
    return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()


notices = fetch("THIRD_PARTY_NOTICES.md").split(f"\n{RULE}\n", 1)[1]
# Missing in Sentry's own list.
webkit = "\n\n".join(header_comment(fetch(f"Sources/Sentry/include/{name}.h")) for name in ("SentryCPU", "SentryCompiler"))
parts = [f"Sentry {VERSION}\n\n" + fetch("LICENSE.md"), notices, "WebKit (BSD 2-Clause)\n\n" + webkit]
(ROOT / "Reporting" / "Acknowledgments.txt").write_text(f"\n\n{RULE}\n\n".join(map(plain, parts)) + "\n")
