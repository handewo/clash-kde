#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
"""Checks that the UI is translatable and that the Chinese is Simplified.

    scripts/i18n-check.py

- Every translation key the QML refers to exists in the English and in the
  Simplified Chinese bundle (a missing one would show as English or as the key).
- English and Chinese carry the same keys.
- Nothing uses `qsTr`: the application ships no Qt catalogs of its own, so those
  strings would always be English.
- Second-level settings and dialogs carry no hard-coded English labels.
- The Chinese bundle contains no Traditional Chinese characters.

Exit code 0 pass, 1 fail.
"""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LOCALES = ROOT / "assets" / "locales"
QML = ROOT / "qml"

# Characters that only occur in Traditional orthography. Shared forms are left
# out on purpose, so a hit is a real find.
TRADITIONAL = set(
    "們這來說時會對開關機網絡連線務數據認證選擇確認刪檔資訊統設進階匯啟節點規則過濾尋為與從無應該讓給還沒裡麼樣辦現經並雖"
    "電腦軟體載圖標題稱類內詳細說錯誤敗測試遲間鐘長寬價變儲讀寫複製貼預覽檢驗導訂閱瀏頁顯隱閉結註冊帳號碼戶斷組區動態狀條項綁業"
    "專權級別記錄輸處發轉產創續畫擊雙單鍵盤視籤欄顏佇執韌憶資庫雲鑰憑範圍鏈繫帥隨際離線復僅隻於後兩個幾髮準誌裏簽週佔佈淨涼館園"
    "圓塊衝廣歲萬興舊裝討評趨車馬驅隊風雜響齊財費貨幹臺"
)

# Labels that are values rather than text: names of technologies, examples,
# anything a user would type.
VALUES = re.compile(
    r"^(clash-kde|Clash KDE|English|简体中文|UDP|TFO|YAML|JavaScript|MTU:|User-Agent:|Web UI|Proxy|Label"
    r"|monospace|Mihomo|any:53|gvisor|CORS|IPv4: |IPv6: |.*://.*|[\d.:,]+|.*%host.*|\*|—|…"
    r"|clash-verge/.*|.*\d+\.\d+\.\d+.*)$"
)
# A property that shows text, assigned a string literal.
LITERAL_LABEL = re.compile(
    r'\b(text|description|title|subtitle|placeholderText|toolTipText)\s*:\s*"((?:[^"\\]|\\.)*)"'
    r'|FormData\.label:\s*"((?:[^"\\]|\\.)*)"'
)
WORD = re.compile(r"[A-Za-z]{3,}")


def bundle(language):
    merged = {}
    for path in sorted((LOCALES / language).glob("*.json")):
        merged[path.stem] = json.loads(path.read_text(encoding="utf-8"))
    return merged


def lookup(tree, dotted):
    node = tree
    for part in dotted.split("."):
        if not isinstance(node, dict) or part not in node:
            return None
        node = node[part]
    return node if isinstance(node, str) else None


def keys_of(tree, prefix=""):
    for name, value in tree.items():
        if isinstance(value, dict):
            yield from keys_of(value, f"{prefix}{name}.")
        else:
            yield f"{prefix}{name}"


def main():
    failures = []
    english, chinese = bundle("en"), bundle("zh")

    # 1. Keys
    key_literal = re.compile(r'"((?:kde|shared|profiles|proxies|connections|rules|logs|settings|layout|home|tests)\.[A-Za-z0-9_.]+)"')
    used = set()
    for path in sorted(QML.rglob("*.qml")):
        used.update(key_literal.findall(path.read_text(encoding="utf-8")))
    for key in sorted(used):
        for language, tree in (("en", english), ("zh", chinese)):
            if lookup(tree, key) is None:
                failures.append(f"{language} has no translation for {key!r}")
    for key in sorted(set(keys_of(english["kde"])) ^ set(keys_of(chinese["kde"]))):
        failures.append(f"kde.json: {key!r} exists in only one of en and zh")

    # 2. Qt's own translation
    for path in sorted(QML.rglob("*.qml")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if re.search(r"\bqsTr\w*\(|QT_TRANSLATE_NOOP|QT_TR_NOOP", line):
                failures.append(f"{path.relative_to(ROOT)}:{number}: uses Qt's own translation, which is always English here")

    # 3. Hard-coded labels
    for path in sorted(QML.rglob("*.qml")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if "I18n." in line:
                continue
            for match in LITERAL_LABEL.finditer(line):
                literal = match.group(2) if match.group(2) is not None else match.group(3)
                if WORD.search(literal) and not VALUES.match(literal):
                    failures.append(
                        f"{path.relative_to(ROOT)}:{number}: {match.group(1)} is the literal {literal!r}, "
                        "not a translation key"
                    )

    # 4. Traditional characters
    for path in sorted((LOCALES / "zh").glob("*.json")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            found = sorted({character for character in line if character in TRADITIONAL})
            if found:
                failures.append(f"{path.relative_to(ROOT)}:{number}: Traditional Chinese {''.join(found)}")

    if failures:
        for failure in failures:
            print(f"i18n-check: FAIL: {failure}")
        return 1
    print(f"i18n-check: PASS ({len(used)} keys resolve in en and zh, no qsTr, no hard-coded labels, zh is Simplified)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
