#!/usr/bin/env python3
"""提交前检查：git 用户信息格式 + commit message 约定。

对应 AGENTS.md 第三节「Git 与提交」中可脚本判定的规则。

用法:
  ./check-commit.py                 # 检查 git 用户信息 + HEAD 的 commit message
  ./check-commit.py <msg-file>      # 检查指定文件（git commit-msg hook 传入的路径）

退出码: 0 全部通过 / 1 有不符合项
"""

import re
import subprocess
import sys

# conventional commit 允许的 type
TYPES = ("feat", "fix", "docs", "style", "refactor", "perf", "test", "build", "ci", "chore", "revert")

# git 用户信息: user.name = aa-bbb（小写字母数字，连字符分隔）
NAME_RE = re.compile(r"^[a-z][a-z0-9]*(?:-[a-z0-9]+)+$")
# user.email = aa@bbb（一个 @ 分隔，域名非空白）
EMAIL_RE = re.compile(r"^[^\s@]+@[^\s@]+$")
# subject = "<type>: <内容>"
SUBJECT_RE = re.compile(r"^(" + "|".join(TYPES) + r"): (.+)$")

errors = []


def check_identity():
    """检查 git 用户信息格式。"""
    name = subprocess.run(["git", "config", "user.name"], capture_output=True, text=True).stdout.strip()
    email = subprocess.run(["git", "config", "user.email"], capture_output=True, text=True).stdout.strip()
    if not NAME_RE.match(name):
        errors.append(f"user.name 格式不符 (期望 aa-bbb): {name!r}")
    if not EMAIL_RE.match(email):
        errors.append(f"user.email 格式不符 (期望 aa@bbb): {email!r}")


def check_message(msg):
    """检查 commit message 格式。"""
    lines = msg.strip().splitlines()
    if not lines:
        errors.append("commit message 为空")
        return

    subject = lines[0]

    # conventional commit + 不写 scope
    m = SUBJECT_RE.match(subject)
    if m:
        pass
    elif re.match(r"^[A-Za-z]+\([^)]*\)!?:", subject):
        errors.append(f"commit message 不写 scope: {subject!r}")
    elif re.match(r"^[A-Za-z]+!?:", subject):
        errors.append(f"未知 type（允许: {', '.join(TYPES)}）: {subject!r}")
    else:
        errors.append(f"不是 conventional commit (<type>: <subject>): {subject!r}")

    # 全英文：subject + 正文均不得含非 ASCII 字符
    for i, line in enumerate(lines, 1):
        if any(ord(c) > 127 for c in line):
            errors.append(f"第 {i} 行含非英文字符: {line!r}")

    # 内容分行：有正文时至少有一行以 "- " 开头的要点
    body = [ln for ln in lines[1:] if ln.strip()]
    if body and not any(re.match(r"^\s*-\s", ln) for ln in body):
        errors.append("正文应按要点分行写（每行以 '- ' 开头）")


def main():
    if len(sys.argv) > 1:
        with open(sys.argv[1], encoding="utf-8") as f:
            check_message(f.read())
    else:
        repo = subprocess.run(
            ["git", "rev-parse", "--is-inside-work-tree"], capture_output=True, text=True
        )
        if repo.returncode != 0 or repo.stdout.strip() != "true":
            print("不在 git 仓库中；请传入 commit message 文件路径，或在仓库内运行。")
            sys.exit(2)
        check_identity()
        msg = subprocess.run(
            ["git", "log", "-1", "--format=%B"], capture_output=True, text=True
        ).stdout
        check_message(msg)

    if errors:
        print("FAIL")
        for e in errors:
            print(" -", e)
        sys.exit(1)
    print("OK")


if __name__ == "__main__":
    main()
