#!/usr/bin/env python3
"""JN-Router website i18n quality gate.

1. Key parity: every locale dictionary must expose exactly the same keys as
   the canonical English dictionary (no missing / no extra).
2. Script purity: no mixed-language remnants —
   - Latin-script locales (en, es, fr, de, pt, ru, ar, it): no CJK / kana /
     Hangul characters (fixed footer.legal_* strings are exempt).
   - ko: Hangul only — no CJK ideographs, no kana.
   - ja: no simplified-only Chinese characters, no Hangul.
   - zh-CN: no traditional-only characters.
   - zh-TW: no simplified-only characters.
Exit code 0 when clean, 1 when any problem is found.
"""
import re
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent / "website" / "assets" / "js" / "i18n"

LATIN_LOCALES = {"en", "es", "fr", "de", "pt", "ru", "ar", "it"}

CJK = re.compile(r"[\u4e00-\u9fff\u3400-\u4dbf]")
KANA = re.compile(r"[\u3040-\u30ff]")
HANGUL = re.compile(r"[\uac00-\ud7af\u1100-\u11ff\u3130-\u318f]")

# Simplified-only characters (invalid in traditional Chinese and in Japanese).
SIMPLIFIED_ONLY = set("会为与个们读写复载关闭启态这从时间样发级别构应响检测试验记录数网软体统计机线丝颜红绿蓝显频简单变换还处结败优势独灵活动预设顶头户码认证输页顺问题见选择环储费据产场专业实参决随内钟开获维际纪绝无适损")
# Japanese uses 内 (shinjitai) and some other forms — exclude from the JA rule.
# Japanese shinjitai legitimately reuse some characters that are simplified-only in Chinese
SIMPLIFIED_ONLY_JA = SIMPLIFIED_ONLY - set("内件独机会数参随体写")  # 维际纪绝无 remain invalid in Japanese too
# Traditional-only characters (invalid in simplified Chinese).
TRADITIONAL_ONLY = set("為與個們讀複載關閉態這從時間樣發級別構應響檢測試驗記錄數網軟體務體統計機線絲顏紅綠藍顯頻簡單變換還處結敗優勢獨靈活動預設頂頭戶碼證認開隨鐘據費選擇環儲請問題見順輸產場專業實參決寫內獲")

KEY_RE = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*:')
DICT_RE = re.compile(r'window\.JNI18N\.dict\["([^"]+)"\]')


def parse_locale(path: Path):
    text = path.read_text(encoding="utf-8")
    match = DICT_RE.search(text)
    if not match:
        raise SystemExit(f"{path.name}: missing window.JNI18N.dict registration")
    code = match.group(1)
    if ",," in text:
        problems.append(f"{path.name}: contains double comma (,,)")
    keys = set()
    for line in text.splitlines():
        km = KEY_RE.match(line)
        if km:
            keys.add(km.group(1))
    return code, keys, text


def main():
    problems = []
    locales = sorted(p.stem for p in BASE.glob("*.js"))
    if "en" not in locales:
        raise SystemExit("missing canonical en.js")

    parsed = {}
    for name in locales:
        code, keys, text = parse_locale(BASE / f"{name}.js")
        if code != name:
            problems.append(f"{name}.js: registers dict[{code!r}] instead of [{name!r}]")
        parsed[name] = (code, keys, text)

    canonical = parsed["en"][1]
    for name, (code, keys, _text) in parsed.items():
        missing = sorted(canonical - keys)
        extra = sorted(keys - canonical)
        if missing:
            problems.append(f"{name}.js: missing {len(missing)} key(s): {', '.join(missing[:8])}{' …' if len(missing) > 8 else ''}")
        if extra:
            problems.append(f"{name}.js: extra {len(extra)} key(s): {', '.join(extra[:8])}{' …' if len(extra) > 8 else ''}")

    for name, (code, _keys, text) in parsed.items():
        for lineno, line in enumerate(text.splitlines(), 1):
            km = KEY_RE.match(line)
            key = km.group(1) if km else ""
            if key.startswith("footer.legal"):
                continue  # fixed legal strings are identical in every locale
            value = km.group(2) if km and len(km.groups()) > 1 else line
            if name in LATIN_LOCALES:
                for pattern, label in ((CJK, "CJK"), (KANA, "kana"), (HANGUL, "hangul")):
                    hits = pattern.findall(value)
                    if hits:
                        problems.append(f"{name}.js:{lineno} [{key}] contains {label}: {''.join(hits[:6])}")
            elif name == "ko":
                for pattern, label in ((CJK, "CJK ideograph"), (KANA, "kana")):
                    hits = pattern.findall(value)
                    if hits:
                        problems.append(f"ko.js:{lineno} [{key}] contains {label}: {''.join(hits[:6])}")
                if HANGUL.search(value) is None and re.search(r"[A-Za-z\u00c0-\u024f]{4,}", value.replace("footer", "")):
                    pass  # Latin tech terms are allowed; no extra rule
            elif name == "ja":
                bad = [ch for ch in value if ch in SIMPLIFIED_ONLY_JA]
                if bad:
                    problems.append(f"ja.js:{lineno} [{key}] simplified-only Chinese: {''.join(bad[:6])}")
                if HANGUL.search(value):
                    problems.append(f"ja.js:{lineno} [{key}] contains hangul")
            elif name == "zh-CN":
                bad = [ch for ch in value if ch in TRADITIONAL_ONLY]
                if bad:
                    problems.append(f"zh-CN.js:{lineno} [{key}] traditional-only: {''.join(bad[:6])}")
                if KANA.search(value):
                    problems.append(f"zh-CN.js:{lineno} [{key}] contains kana")
            elif name == "zh-TW":
                bad = [ch for ch in value if ch in SIMPLIFIED_ONLY]
                if bad:
                    problems.append(f"zh-TW.js:{lineno} [{key}] simplified-only: {''.join(bad[:6])}")
                if KANA.search(value):
                    problems.append(f"zh-TW.js:{lineno} [{key}] contains kana")

    if problems:
        print(f"i18n check FAILED — {len(problems)} problem(s):")
        for problem in problems:
            print("  -", problem)
        return 1
    total = sum(len(parsed[n][1]) for n in parsed)
    print(f"i18n check OK — {len(parsed)} locales, {len(canonical)} keys each ({total} entries), scripts clean.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
