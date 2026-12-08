#!/usr/bin/env python3
"""Repository validation script for firmware, dashboard, and Firebase config."""
import html.parser
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def check_ino_braces(ino_path):
    with open(ino_path, "r", encoding="utf-8") as f:
        text = f.read()

    # Single-pass lexer so // inside "https://..." strings is never treated as a comment
    pairs = {"(": ")", "[": "]", "{": "}"}
    stack = []
    i = 0
    n = len(text)
    in_str = False
    in_char = False
    in_line_comment = False
    in_block_comment = False

    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
        elif in_block_comment:
            if ch == "*" and nxt == "/":
                in_block_comment = False
                i += 1
        elif in_str:
            if ch == "\\":
                i += 1
            elif ch == '"':
                in_str = False
        elif in_char:
            if ch == "\\":
                i += 1
            elif ch == "'":
                in_char = False
        else:
            if ch == "/" and nxt == "/":
                in_line_comment = True
                i += 1
            elif ch == "/" and nxt == "*":
                in_block_comment = True
                i += 1
            elif ch == '"':
                in_str = True
            elif ch == "'":
                in_char = True
            elif ch in pairs:
                stack.append(pairs[ch])
            elif ch in pairs.values():
                if not stack or stack.pop() != ch:
                    raise AssertionError(f"Unmatched '{ch}' in {ino_path} at offset {i}")
        i += 1

    if stack:
        raise AssertionError(f"Unclosed delimiter(s) {stack} in {ino_path}")
    print(f"[PASS] Firmware delimiter check: {os.path.relpath(ino_path, ROOT)}")


class TagChecker(html.parser.HTMLParser):
    VOID = {
        "area", "base", "br", "col", "embed", "hr", "img",
        "input", "link", "meta", "param", "source", "track", "wbr",
    }

    def __init__(self):
        super().__init__()
        self.stack = []
        self.errors = []

    def handle_starttag(self, tag, attrs):
        if tag.lower() not in self.VOID:
            self.stack.append((tag.lower(), self.getpos()[0]))

    def handle_endtag(self, tag):
        t = tag.lower()
        if t in self.VOID:
            return
        if not self.stack:
            self.errors.append(f"Unexpected </{t}> at line {self.getpos()[0]}")
            return
        expected, line = self.stack.pop()
        if expected != t:
            self.errors.append(
                f"Mismatched tag: expected </{expected}> (from line {line}), got </{t}> at line {self.getpos()[0]}"
            )


def check_dashboard(html_path):
    with open(html_path, "r", encoding="utf-8") as f:
        content = f.read()
    checker = TagChecker()
    checker.feed(content)
    if checker.errors:
        raise AssertionError("HTML errors: " + "; ".join(checker.errors[:5]))
    print(f"[PASS] Dashboard HTML structure: {os.path.relpath(html_path, ROOT)}")

    scripts = re.findall(r"<script(?:\s+type=\"module\")?>(.*?)</script>", content, re.DOTALL)
    for idx, script in enumerate(scripts):
        tmp_js = os.path.join(ROOT, f".validate_tmp_{idx}.mjs")
        try:
            with open(tmp_js, "w", encoding="utf-8") as sf:
                sf.write(script)
            res = subprocess.run(["node", "-c", tmp_js], capture_output=True, text=True)
            if res.returncode != 0:
                raise AssertionError(f"JS syntax error in script #{idx}: {res.stderr}")
            print(f"[PASS] Dashboard JS syntax check (Node.js): script #{idx}")
        except FileNotFoundError:
            print("[SKIP] Node.js not installed; skipped JS syntax check.")
        finally:
            if os.path.exists(tmp_js):
                os.remove(tmp_js)


def check_firebase_config(fb_json_path):
    with open(fb_json_path, "r", encoding="utf-8") as f:
        cfg = json.load(f)
    public_dir = cfg.get("hosting", {}).get("public")
    assert public_dir, "firebase.json missing hosting.public"
    target_index = os.path.join(ROOT, public_dir, "index.html")
    assert os.path.isfile(target_index), f"Missing {target_index} referenced by firebase.json"
    print(f"[PASS] Firebase hosting target verified: {public_dir}/index.html")


    rules_rel = cfg.get("database", {}).get("rules")
    if rules_rel:
        rules_path = os.path.join(ROOT, rules_rel)
        assert os.path.isfile(rules_path), f"Missing {rules_path} referenced by firebase.json"
        with open(rules_path, "r", encoding="utf-8") as rf:
            json.load(rf)
        print(f"[PASS] Firebase database rules JSON verified: {rules_rel}")


def check_security_invariants():
    ino_text = open(os.path.join(ROOT, "firmware", "main", "main.ino"), "r", encoding="utf-8").read()
    assert "setInsecure(" not in ino_text, "Insecure TLS setInsecure() must not appear in firmware/main/main.ino"
    assert "setCACert(" in ino_text, "Expected setCACert() TLS verification in firmware/main/main.ino"
    print("[PASS] Firmware TLS verification check: no setInsecure(), setCACert() present")

    pub_text = open(os.path.join(ROOT, "dashboard", "index.html"), "r", encoding="utf-8").read()
    assert "firebase-auth.js" not in pub_text, "Public dashboard must not import firebase-auth.js"
    assert "calibration_command" not in pub_text, "Public dashboard must not read/write calibration_command"
    for write_pat in [r"\bset\s*\(\s*ref\s*\(", r"\bupdate\s*\(\s*ref\s*\(", r"\bpush\s*\(\s*ref\s*\(", r"\bremove\s*\(\s*ref\s*\("]:
        assert not re.search(write_pat, pub_text), f"Public dashboard must remain read-only (matched {write_pat})"
    print("[PASS] Public dashboard read-only security check")

    gi_text = open(os.path.join(ROOT, ".gitignore"), "r", encoding="utf-8").read()
    assert "secrets.h" in gi_text, ".gitignore must exclude secrets.h"
    print("[PASS] .gitignore excludes secrets.h")


if __name__ == "__main__":
    check_ino_braces(os.path.join(ROOT, "firmware", "main", "main.ino"))
    check_dashboard(os.path.join(ROOT, "dashboard", "index.html"))
    admin_html = os.path.join(ROOT, "dashboard", "admin", "index.html")
    if os.path.isfile(admin_html):
        check_dashboard(admin_html)
    check_firebase_config(os.path.join(ROOT, "firebase.json"))
    check_security_invariants()
    print("All repository checks passed.")
