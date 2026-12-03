#!/usr/bin/env python3
"""Design/API guardrails for BiliView.

This is intentionally small: it protects the rules that are cheap to enforce
mechanically. Visual hierarchy still needs human review on the device.
"""
from __future__ import annotations
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
IOS = ROOT / "ios"
TEXT_SUFFIXES = {".m", ".h"}
errors: list[str] = []

def files():
    for path in sorted(IOS.rglob("*")):
        if path.suffix in TEXT_SUFFIXES:
            yield path

for path in files():
    rel = path.relative_to(ROOT)
    text = path.read_text(encoding="utf-8", errors="replace")
    is_theme = path.name == "BNTheme.m"
    if not is_theme:
        for match in re.finditer(r"0x[0-9A-Fa-f]{6}", text):
            line = text.count("\n", 0, match.start()) + 1
            errors.append(f"{rel}:{line}: hard-coded colour; add a BNColorRole instead")
        for match in re.finditer(r"cornerRadius\s*=\s*[0-9]", text):
            line = text.count("\n", 0, match.start()) + 1
            errors.append(f"{rel}:{line}: hard-coded radius; use BNRadius")
        for match in re.finditer(r"(systemFontOfSize|monospacedDigitSystemFontOfSize)\s*:", text):
            line = text.count("\n", 0, match.start()) + 1
            errors.append(f"{rel}:{line}: font outside BNTheme; use BNTextRole")
    for banned, message in {
        "systemImageNamed": "SF Symbols are not available on iOS 10; use the Tabler bundle",
        "safeAreaInsets": "safeAreaInsets is iOS 11+; use topLayoutGuide/bottomLayoutGuide",
        "UIFontMetrics": "UIFontMetrics is iOS 11+; use explicit text roles",
        "UINavigationBarAppearance": "UINavigationBarAppearance is iOS 13+",
        "largeTitleTextAttributes": "large titles are iOS 11+",
        "WKWebView": "no WebView shell is allowed in this project",
    }.items():
        if banned in text:
            line = text.count("\n", 0, text.index(banned)) + 1
            errors.append(f"{rel}:{line}: {message}")

if errors:
    print("design check failed:")
    for error in errors:
        print(" -", error)
    sys.exit(1)
print("design check: ok (tokens, iOS 10 API, no WebView)")
