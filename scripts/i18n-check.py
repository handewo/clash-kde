#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
"""Checks that the UI is translated into every language the Settings offer.

    scripts/i18n-check.py

A language is a directory under `assets/locales/` holding Clash Verge Rev's
files and the application's own `kde.json`.

- Every translation key the QML refers to exists in every language's bundle (a
  missing one would show as English or as the key).
- A string of Clash Verge Rev's files that is still English in a language is
  not referred to: such a string is the application's own instead, translated
  in every `kde.json`.
- Every language carries `kde.json` with English's keys, the same placeholders
  in each string, and nothing empty.
- No string is left in English where the language has words of its own for it,
  beyond the ones listed in SAME_AS_ENGLISH.
- Nothing uses `qsTr`: the application ships no Qt catalogs of its own, so those
  strings would always be English.
- Second-level settings and dialogs carry no hard-coded English labels.
- The Simplified Chinese bundle contains no Traditional Chinese characters, and
  the Traditional Chinese one contains no Simplified ones and is not a copy of
  the Simplified one.

Exit code 0 pass, 1 fail.
"""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LOCALES = ROOT / "assets" / "locales"
QML = ROOT / "qml"

# Characters that only one of the two Chinese scripts writes. A character that
# both scripts use (台, 后, 只, 制 in 控制器, 注 in 注意, 系 in 系統, 周, 志, 卷,
# 舍, 托, 划, 于, 准, 范, 布, 云, 占) is in neither list, so a hit is a real find,
# with one exception kept on purpose: 里, 并, 复, 据, 册 and 别 stay in the
# Simplified list although Traditional text could use them in a rare word
# (公里, 拮据), because 里面, 并且 and 复制 left unconverted would otherwise
# show no other character.
# The lists were generated with OpenCC's character table and cover every
# character the two bundles use and each one's other form. A character that a new
# string brings in is not checked until it is added here.
TRADITIONAL = set(
    "丟並佈佔併來個偵備傳僅儀優儲內兩冊別刪則剛創劃動務匯區協參員問啓啟單嗎嘗嚴國圍圖執場塊壓夾學實寫寬將專尋對導層屬帳帶幀庫強彈後徑從復態憑憶應懶懸戶捨捲換擁擇擊據擬擴攔敗數斷於時暫書會條"
    "棄棧業極標機檔檢欄權歸殘決沒況淺測湊準滾潰濾瀏為無熱營爲狀獨獲現環產異當疊發監盤確碼礎種稱穩節範篩簡紀級細終組結絕絡統綁經維網綴緊緒線編縮總織繞繼續義聯聽腦腳臺與舊蓋處虛號衛裏裝裡製複"
    "見規視覺覽觸訂計訊託記訪設許診註詞詢試話該詳誌認語誤說調請證識議護讀變讓負貼資賬躍軟較載輕輯輸轉辦這連週進運過達遞遠適遲遷選遺還邏銷錄錯鍵鍾鎖鏈鐘鑰長閉開間閱關階際隨險隱雜離雲電靈靜響"
    "頁項順須預頭頻題額顏類顯驗驟體點"
)
SIMPLIFIED = set(
    "与专业丢两严个为义书产仅从仪优会传体侦储关内册写决况凑凭击则刚创删别办务动区协单卫压参发变叠号吗听启员响围国图场块处备复头夹学实宽对寻导将尝层属帐带帧并库应开异弃弹强归当录径忆态总悬懒"
    "户执扩护拟拥拦择换据数断无旧时显暂机杂权条来极标栈栏档检残汇没浅测浏溃滚滤灵点热状独环现电监盖盘码础确离种称稳筛简类紧级纪线组细织终经绑结绕络绝统继绪续维缀编缩网联脑脚节获营虚装见规视"
    "览觉触计订认让议讯记许设访证识诊词试话询该详语误说请读调负败账贴资跃转软轻载较辑输达迁过运还这进远连迟适选递逻遗里钟钥链销锁错键长闭问间阅阶际险随隐静页项顺须预频题颜额验骤"
)
CJK = re.compile(r"[㐀-鿿豈-﫿]")
PLACEHOLDER = re.compile(r"\{\{[^{}]+\}\}")
WORD = re.compile(r"[A-Za-z]{3,}")

# Strings that are the same in a language as in English on purpose: names of
# technologies and of the application, and terms that language writes in
# English. Only strings of three or more words need to be listed.
SAME_AS_ENGLISH = {
    "zh": set(),
    "zhtw": set(),
    "jp": set(),
    "ko": set(),
    "ar": set(),
    "fa": set(),
    "de": set(),
    "es": set(),
    "pt": set(),
    "ru": set(),
    "tr": set(),
    "id": set(),
    "tt": set(),
}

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


def bundle(language):
    merged = {}
    for path in sorted((LOCALES / language).glob("*.json")):
        merged[path.stem] = json.loads(path.read_text(encoding="utf-8"))
    return merged


def strings(tree, prefix=""):
    """The string leaves of a tree, by dotted key."""
    for name, value in tree.items():
        if isinstance(value, dict):
            yield from strings(value, f"{prefix}{name}.")
        elif isinstance(value, str):
            yield f"{prefix}{name}", value


def lookup(tree, dotted):
    node = tree
    for part in dotted.split("."):
        if not isinstance(node, dict) or part not in node:
            return None
        node = node[part]
    return node if isinstance(node, str) else None


def words(text):
    return len(WORD.findall(text))


def check_own_strings(english, failures):
    """Every language's `kde.json` against the English one."""
    reference = dict(strings(english["kde"]))
    for language in sorted(p.name for p in LOCALES.iterdir() if p.is_dir()):
        path = LOCALES / language / "kde.json"
        if not path.exists():
            failures.append(f"{language} has no kde.json: the application's own strings would all be English")
            continue
        own = dict(strings(json.loads(path.read_text(encoding="utf-8"))))
        for key in sorted(reference.keys() - own.keys()):
            failures.append(f"{language}/kde.json: no translation for {key!r}")
        for key in sorted(own.keys() - reference.keys()):
            failures.append(f"{language}/kde.json: {key!r} is not in the English file")
        for key in sorted(reference.keys() & own.keys()):
            value, expected = own[key], reference[key]
            if not value.strip():
                failures.append(f"{language}/kde.json: {key!r} is empty")
                continue
            if sorted(PLACEHOLDER.findall(value)) != sorted(PLACEHOLDER.findall(expected)):
                failures.append(
                    f"{language}/kde.json: {key!r} has placeholders {PLACEHOLDER.findall(value)}, English has {PLACEHOLDER.findall(expected)}"
                )
            if language != "en" and value == expected and words(value) >= 3 and expected not in SAME_AS_ENGLISH.get(language, set()):
                failures.append(f"{language}/kde.json: {key!r} is still English: {value!r}")


def check_chinese(bundles, failures):
    simplified = dict(strings(bundles["zh"]["kde"]))
    for path in sorted((LOCALES / "zh").glob("*.json")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            found = sorted({character for character in line if character in TRADITIONAL})
            if found:
                failures.append(f"{path.relative_to(ROOT)}:{number}: Traditional Chinese {''.join(found)}")
    path = LOCALES / "zhtw" / "kde.json"
    if path.exists():
        traditional = dict(strings(json.loads(path.read_text(encoding="utf-8"))))
        for key, value in traditional.items():
            found = sorted({character for character in value if character in SIMPLIFIED})
            if found:
                failures.append(f"zhtw/kde.json: {key!r} has Simplified Chinese {''.join(found)}")
            # A long string that is the same as the Simplified one was not converted.
            if len(CJK.findall(value)) >= 8 and value == simplified.get(key):
                failures.append(f"zhtw/kde.json: {key!r} is the Simplified Chinese string: {value!r}")


def main():
    failures = []
    languages = sorted(p.name for p in LOCALES.iterdir() if p.is_dir())
    bundles = {language: bundle(language) for language in languages}

    # 1. Keys
    key_literal = re.compile(r'"((?:kde|shared|profiles|proxies|connections|rules|logs|settings|layout|home|tests)\.[A-Za-z0-9_.]+)"')
    # A key ends in a word. A quoted name that ends in a file's extension is a
    # file's name, such as the self-test's "profiles.yaml".
    file_name = re.compile(r"\.(?:ya?ml|json|js)$")
    used = set()
    for path in sorted(QML.rglob("*.qml")):
        used.update(key for key in key_literal.findall(path.read_text(encoding="utf-8")) if not file_name.search(key))
    for key in sorted(used):
        for language in languages:
            if lookup(bundles[language], key) is None:
                failures.append(f"{language} has no translation for {key!r}")

    # Clash Verge Rev's files leave some strings in English for some languages.
    # One of those would show in English there, so it becomes the application's
    # own string instead, translated in every `kde.json`.
    for key in sorted(used):
        if key.startswith("kde."):
            continue
        english = lookup(bundles["en"], key)
        for language in languages:
            value = lookup(bundles[language], key)
            if language != "en" and value is not None and value == english and words(value) >= 3:
                failures.append(
                    f"{language}: {key!r} is English in Clash Verge Rev's file ({value!r}); "
                    "give it a key of kde.json, translated in every language"
                )

    # 2. The application's own strings
    check_own_strings(bundles["en"], failures)

    # 3. Qt's own translation
    for path in sorted(QML.rglob("*.qml")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if re.search(r"\bqsTr\w*\(|QT_TRANSLATE_NOOP|QT_TR_NOOP", line):
                failures.append(f"{path.relative_to(ROOT)}:{number}: uses Qt's own translation, which is always English here")

    # 4. Hard-coded labels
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

    # 5. Chinese
    check_chinese(bundles, failures)

    if failures:
        for failure in failures:
            print(f"i18n-check: FAIL: {failure}")
        return 1
    print(
        f"i18n-check: PASS ({len(used)} keys resolve in {len(languages)} languages, "
        "every language has every own string with its placeholders, no qsTr, no hard-coded labels, "
        "zh is Simplified and zhtw Traditional)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
