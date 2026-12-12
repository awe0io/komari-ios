#!/usr/bin/env python3
"""生成 SideStore / AltStore 的软件源 apps.json，随每个 Release 一起发。

用法：altstore-source.py <Komari.app 路径> <版本> <构建号> <IPA 下载地址> <IPA 文件> <输出路径>
软件源地址固定为 releases/latest/download/apps.json，用户加一次就能一直收到新版。
权限从打好的 Info.plist 里读：和 IPA 对不上时 AltStore 会拒绝安装。
"""
import datetime
import json
import os
import plistlib
import sys

app, version, build, ipa_url, ipa_file, out = sys.argv[1:7]
repo = os.environ.get("GITHUB_REPOSITORY", "awe0io/komari-ios")

with open(os.path.join(app, "Info.plist"), "rb") as f:
    info = plistlib.load(f)

privacy = {k: v for k, v in info.items() if k.startswith("NS") and k.endswith("UsageDescription")}
icon = f"https://raw.githubusercontent.com/{repo}/main/App/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
description = "Komari 服务器监控的原生 iOS 客户端：实时状态、图表、小组件，以及面板后台管理。"

source = {
    "name": "Komari",
    "identifier": "io.awe0.komari.source",
    "subtitle": "Komari 服务器监控",
    "sourceURL": f"https://github.com/{repo}/releases/latest/download/apps.json",
    "iconURL": icon,
    "website": f"https://github.com/{repo}",
    "tintColor": "#007AFF",
    "apps": [{
        "name": "Komari",
        "bundleIdentifier": info["CFBundleIdentifier"],
        "developerName": repo.split("/")[0],
        "subtitle": "服务器监控",
        "localizedDescription": description,
        "iconURL": icon,
        "tintColor": "#007AFF",
        "category": "utilities",
        "versions": [{
            "version": version,
            "buildVersion": str(build),
            "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "localizedDescription": f"Komari {version}（构建 {build}）",
            "downloadURL": ipa_url,
            "size": os.path.getsize(ipa_file),
            "minOSVersion": info.get("MinimumOSVersion", "17.0"),
        }],
        # 未签名的 IPA 没有自带权利，由自签工具签名时加
        "appPermissions": {"entitlements": [], "privacy": privacy},
    }],
    "news": [],
}

with open(out, "w", encoding="utf-8") as f:
    json.dump(source, f, ensure_ascii=False, indent=2)
print(f"已生成软件源 {out}：{version}（{build}）")
