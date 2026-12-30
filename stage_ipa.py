#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
stage_ipa.py — Windows 本机装配脚本：
1. 解出 CI 下载的 worldol-shell-unsigned.ipa（Payload/WorldOL.app）；
2. 从 qrx210.apk 抽 assets/www 全量进 app/www/；
3. 用 client/icon.png 生成 120/180 图标，写进 Info.plist 的 CFBundleIcons；
4. 复制 ios 补丁 js 到 www/ios/，在 standalone.html <head> 首行注入引用（幂等）；
5. 重打包 worldol-ios-<ver>-unsigned.ipa。

只读 APK，不修改 D:\\apkout\\qrx 下任何文件。
补丁文件缺失时只告警、不失败。
"""
import argparse
import hashlib
import io
import plistlib
import shutil
import sys
import tempfile
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
DEFAULT_APK = Path(r"D:\apkout\qrx\qrx210.apk")
DEFAULT_SHELL = ROOT / "worldol-shell-unsigned.ipa"
DEFAULT_PATCH = ROOT.parent / "适配补丁" / "worldol-ios-patch.js"

WWW_PREFIX = "assets/www/"
ENTRY_HTML = "client/standalone.html"
PATCH_NAME = "worldol-ios-patch.js"
PATCH_RELATIVE = "ios/" + PATCH_NAME
PATCH_TAG = '<script src="../ios/' + PATCH_NAME + '"></script>'
PATCH_MARKER = "../ios/" + PATCH_NAME


LOG_LINES = []


def log(*args):
    line = " ".join(str(a) for a in args)
    print(line, flush=True)
    LOG_LINES.append(line)


def sha256_of(path: Path, chunk=1 << 20) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            block = f.read(chunk)
            if not block:
                break
            h.update(block)
    return h.hexdigest()


def write_report(out: Path, digest: str, extra: dict):
    """写校验和 + 装配日志（不产出任何签名物）。"""
    ts = time.strftime("%Y%m%d-%H%M%S")
    sha_file = out.with_name(out.name + ".sha256")
    sha_file.write_text(f"{digest}  {out.name}\n", encoding="utf-8")
    report = out.parent / f"装配日志-{ts}.txt"
    lines = [
        "# 世界OL iOS 未签名装配日志",
        f"时间: {time.strftime('%Y-%m-%d %H:%M:%S')}",
        f"成品: {out.name}",
        f"体积: {out.stat().st_size} B ({out.stat().st_size / 1048576:.1f} MB)",
        f"SHA-256: {digest}",
        f"校验和文件: {sha_file.name}",
        "签名状态: UNSIGNED（本流程不含任何签名步骤）",
        "",
        "## 参数",
    ]
    for k, v in extra.items():
        lines.append(f"- {k}: {v}")
    lines += ["", "## 装配步骤"] + LOG_LINES
    report.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return sha_file, report


def www_members(zf):
    return [i for i in zf.infolist() if i.filename.startswith(WWW_PREFIX) and not i.is_dir()]


def inject_patch(html: str) -> str:
    if "<head>" not in html:
        raise SystemExit("standalone.html 中未找到 <head>，无法注入补丁脚本")
    if PATCH_MARKER in html:
        return html  # 幂等：已插过，不重复插入
    return html.replace("<head>", "<head>" + PATCH_TAG, 1)


def render_icons(icon_bytes: bytes, out_dir: Path) -> dict:
    from PIL import Image

    img = Image.open(io.BytesIO(icon_bytes)).convert("RGBA")
    sizes = {"AppIcon60x60@2x.png": 120, "AppIcon60x60@3x.png": 180}
    out = {}
    for name, px in sizes.items():
        resized = img.resize((px, px), Image.LANCZOS)
        target = out_dir / name
        resized.save(target, "PNG")
        out[name] = target
    return out


def main():
    ap = argparse.ArgumentParser(description="装配 iOS 成品 IPA（只读 APK）")
    ap.add_argument("--apk", default=str(DEFAULT_APK))
    ap.add_argument("--shell-ipa", default=str(DEFAULT_SHELL))
    ap.add_argument("--patch", default=str(DEFAULT_PATCH))
    ap.add_argument("--out", default=None, help="成品 IPA 路径，默认 worldol-ios-<ver>-unsigned.ipa")
    ap.add_argument("--dry-run", action="store_true",
                    help="只读 APK + 校验注入 + 图标生成到临时目录，不读取壳 IPA、不写成品")
    args = ap.parse_args()

    apk = Path(args.apk)
    patch = Path(args.patch)
    if not apk.exists():
        raise SystemExit(f"APK 不存在: {apk}")

    # 1. APK 资源盘点
    with zipfile.ZipFile(apk) as z:
        members = www_members(z)
        log(f"[1] APK 内 www 文件数: {len(members)}")
        if not members:
            raise SystemExit("APK 内未找到 assets/www")
        icon_entry = next((m for m in members if m.filename == WWW_PREFIX + "client/icon.png"), None)
        if icon_entry is None:
            raise SystemExit("未找到 assets/www/client/icon.png")
        icon_bytes = z.read(icon_entry.filename)
        html = z.read(WWW_PREFIX + ENTRY_HTML).decode("utf-8")

    # 2. 入口页注入幂等校验
    injected = inject_patch(html)
    if PATCH_MARKER not in injected:
        raise SystemExit("注入校验失败")
    if injected.count(PATCH_TAG) != 1:
        raise SystemExit("注入校验失败：补丁脚本标签出现多次")
    log("[2] 入口页补丁注入校验通过（幂等，重复执行不重复插入）")

    # 3. 图标生成
    tmp = Path(tempfile.mkdtemp(prefix="wol-ios-stage-"))
    try:
        icons = render_icons(icon_bytes, tmp)
        for name, path in icons.items():
            log(f"[3] 图标 {name} -> {path.stat().st_size} B")

        if not patch.exists():
            log(f"[!] 补丁文件尚不存在: {patch}（正式打包将跳过复制，不阻断）")

        if args.dry_run:
            log("[4] dry-run：未读取壳 IPA，未写成品 IPA")
            log("dry-run 完成")
            return

        # 4. 解壳 IPA
        shell = Path(args.shell_ipa)
        if not shell.exists():
            raise SystemExit(f"壳 IPA 不存在: {shell}（需先在 macOS / GitHub Actions 编译壳）")
        staging = tmp / "stage"
        staging.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(shell) as z:
            z.extractall(staging)

        app_root = next((staging / "Payload").glob("*.app"))
        log(f"[4] 壳应用: {app_root.name}")

        # 5. 抽 www 进 app/www/
        www_root = app_root / "www"
        www_root.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(apk) as z:
            for m in members:
                rel = m.filename[len(WWW_PREFIX):]
                target = www_root / rel
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(z.read(m.filename))
        log(f"[5] www 已写入: {len(members)} 个文件")

        # 6. 图标落位 + Info.plist 写 CFBundleIcons
        for name, path in icons.items():
            shutil.copy2(path, app_root / name)
        plist_path = app_root / "Info.plist"
        plist = plistlib.loads(plist_path.read_bytes())
        plist["CFBundleIcons"] = {
            "CFBundlePrimaryIcon": {"CFBundleIconFiles": ["AppIcon60x60"]}
        }
        plist_path.write_bytes(plistlib.dumps(plist))

        # 7. 补丁 js 复制（缺失仅告警）
        if patch.exists():
            patch_dir = app_root / "www" / "ios"
            patch_dir.mkdir(parents=True, exist_ok=True)
            shutil.copy2(patch, patch_dir / PATCH_NAME)
            log("[6] 补丁 js 已复制到 www/ios/" + PATCH_NAME)
        else:
            log("[6] 跳过补丁 js 复制（文件不存在）")

        # 8. 入口页写入注入后内容
        (www_root / ENTRY_HTML).write_bytes(injected.encode("utf-8"))

        # 9. 重打包
        version = plist.get("CFBundleShortVersionString", "1.0.0")
        out = Path(args.out) if args.out else ROOT / f"worldol-ios-{version}-unsigned.ipa"
        if out.exists():
            out.unlink()
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
            for f in sorted(staging.rglob("*")):
                if f.is_file():
                    z.write(f, f.relative_to(staging).as_posix())
        log(f"[7] 成品: {out} ({out.stat().st_size} B)")

        # 10. 校验和 + 装配日志
        digest = sha256_of(out)
        sha_file, report = write_report(out, digest, {
            "APK": str(apk),
            "APK 体积": f"{apk.stat().st_size} B",
            "壳 IPA": str(shell),
            "www 文件数": len(members),
            "补丁": str(patch) if patch.exists() else "缺失（跳过）",
            "bundle id": plist.get("CFBundleIdentifier", "?"),
            "版本": f"{version}({plist.get('CFBundleVersion', '?')})",
            "MinimumOSVersion": plist.get("MinimumOSVersion", "?"),
        })
        log(f"[8] SHA-256: {digest}")
        log(f"[9] 校验和文件: {sha_file.name}　装配日志: {report.name}")
        log("[10] 签名状态: UNSIGNED —— 本流程不含任何签名步骤，签名请在拿到包的一侧完成")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
