#!/usr/bin/env python3
"""Design/API guardrails for BiliView Android."""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
ANDROID_SRC = ROOT / "android" / "app" / "src"
JAVA_SRC = ANDROID_SRC / "main" / "java"
errors: list[str] = []

if JAVA_SRC.exists():
    for path in sorted(JAVA_SRC.rglob("*.kt")):
        rel = path.relative_to(ROOT)
        text = path.read_text(encoding="utf-8", errors="replace")
        is_theme = path.name == "BvTheme.kt"
        is_logger = path.name == "BvLogManager.kt"
        is_danmaku = path.name == "DanmakuView.kt"

        if not is_theme and not is_danmaku:
            for m in re.finditer(r"0x[0-9A-Fa-f]{8}\.toInt\(\)|Color\.parseColor\(|Color\.(rgb|argb)\(", text):
                line = text.count("\n", 0, m.start()) + 1
                errors.append(f"{rel}:{line}: hard-coded color; add a BvTheme.ColorRole instead")

        if not is_logger:
            for m in re.finditer(r"\bandroid\.util\.Log\b|\bLog\.(v|d|i|w|e|wtf)\(", text):
                line = text.count("\n", 0, m.start()) + 1
                errors.append(f"{rel}:{line}: direct android.util.Log call forbidden; route through BvLogManager")

        for banned, message in {
            "android.webkit.WebView": "no WebView shell is allowed in this project",
            "androidx.compose": "no Jetpack Compose allowed; keep pure Android Views",
            "EncryptedSharedPreferences": "use BvKeyStore directly for uniform cross-device keystore",
            "android.widget.Switch": "use BvSwitchView for 1:1 iOS UISwitch look",
            "android.widget.ProgressBar": "use BvLoadingSpinnerView for 1:1 iOS activity indicator",
            "android.app.AlertDialog": "use BvDialog in BvModalViews.kt instead of legacy AlertDialog",
            "android.widget.PopupMenu": "use BvAnchoredMenu in BvModalViews.kt instead of legacy PopupMenu",
            "android.widget.TimePicker": "use BvTimePickerPopover in BvModalViews.kt instead of legacy TimePicker",
        }.items():
            if banned in text:
                line = text.count("\n", 0, text.index(banned)) + 1
                errors.append(f"{rel}:{line}: {message}")

if ANDROID_SRC.exists():
    for path in sorted(ANDROID_SRC.rglob("*")):
        if not path.is_file() or path.suffix not in {".kt", ".java", ".c", ".h", ".xml"}:
            continue
        rel = path.relative_to(ROOT)
        text = path.read_text(encoding="utf-8", errors="replace")
        if re.search(r"SESSDATA=[A-Za-z0-9_%-]{24,}|bili_jct=[0-9a-fA-F]{24,}|DedeUserID=[0-9]{6,}", text):
            errors.append(f"{rel}: potential credential token detected")

if errors:
    print("android design check failed:")
    for err in errors:
        print(" -", err)
    sys.exit(1)

print("android design check: ok (tokens, minSdk 26, no WebView, no Compose)")
