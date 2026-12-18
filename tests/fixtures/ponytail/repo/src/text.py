"""Shared text helpers."""

import re


def slugify(title):
    """Lowercase, keep letters and digits, join words with single dashes."""
    words = re.findall(r"[a-z0-9]+", title.lower())
    return "-".join(words)
