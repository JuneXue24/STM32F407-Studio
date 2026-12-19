"""固件脚本共用的 Clang 入口；不依赖 shell，也不改变默认目标架构。"""
import os
import shutil
import sys


def clang_command():
    # 覆盖值是单个可执行文件路径，允许路径含空格，禁止拆成 shell 命令。
    override = os.environ.get("STUDIO_CLANG")
    if override:
        return [override]
    if sys.platform == "darwin":
        return ["xcrun", "clang"]
    compiler = shutil.which("clang")
    if compiler:
        return [compiler]
    raise RuntimeError("需要 Clang；请安装 clang 或用 STUDIO_CLANG 指定可执行文件路径")
