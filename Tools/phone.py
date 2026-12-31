#!/usr/bin/env python3
"""Read-only iPhone check by default. --install uses a previously selected Xcode team."""
from pathlib import Path
from datetime import datetime, timezone
import argparse
import json
import os
import plistlib
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "Xuyu.xcodeproj"
SIGNED = ROOT / ".build" / "Signed"
APP = SIGNED / "Build/Products/Release-iphoneos/Xuyu.app"
XCODE = Path(os.environ.get("DEVELOPER_DIR","/Applications/Xcode.app/Contents/Developer"))
os.environ["DEVELOPER_DIR"] = str(XCODE)
os.chdir(ROOT)

def run(*args, timeout=30):
    return subprocess.run(args,stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=True,timeout=timeout).stdout

def lock_state(device):
    result = json.loads(run("xcrun", "devicectl", "device", "info", "lockState",
                            "--device", device, "--timeout", "12", "--json-output", "-", "--quiet"))
    return result["result"]["passcodeRequired"]

def phones(bundles):
    info = json.loads(run("xcrun","devicectl","list","devices","--timeout","12","--json-output","-","--quiet"))
    devices, idle = [], []
    for item in info["result"]["devices"]:
        hw=item.get("hardwareProperties",{}) or item.get("properties",{}).get("hardware",{})
        connection=item.get("connectionProperties",{}) or item.get("properties",{}).get("connection",{})
        if hw.get("deviceType")!="iPhone" or hw.get("reality")!="physical":
            continue
        if connection.get("pairingState")!="paired" or not hw.get("udid") or not item.get("identifier"):
            continue
        phone = hw["udid"], item["identifier"]
        wireless = connection.get("transportType") == "localNetwork"
        if connection.get("tunnelState")=="connected":
            devices.append(phone)
            if wireless:
                print("已通过局域网连接 iPhone，无需数据线。")
        elif wireless:
            idle.append(phone)
    # CoreDevice drops inactive Wi-Fi tunnels. Probe only a phone that both
    # locally signed products identify, never all devices remembered by Xcode.
    if not devices and APP.is_dir():
        candidates = []
        for udid, device in idle:
            try:
                signed_build(APP, udid, bundles)
                candidates.append((udid, device))
            except (subprocess.SubprocessError, OSError, KeyError, ValueError, plistlib.InvalidFileException):
                continue
        if len(candidates) > 1:
            print("上次签名包含多部无线设备，请在 Xcode 中指定目标。")
        elif candidates:
            udid, device = candidates[0]
            try:
                locked = lock_state(device)
            except (subprocess.SubprocessError, OSError, KeyError, ValueError):
                print("暂时无法连接已配对的 iPhone。请解锁手机，确保两端处于同一局域网。")
            else:
                devices.append((udid, device))
                print("已重新建立 iPhone 无线连接。" + ("请在安装前解锁手机。" if locked else ""))
    return devices

def target(name):
    obj = json.loads(run("xcodebuild","-project",PROJECT,"-target",name,"-configuration","Release","-sdk","iphoneos","-showBuildSettings","-json",timeout=90))
    return next(t["buildSettings"] for t in obj if t["target"] == name)

def signed_build(app, udid, bundles):
    """The previous build may be expired. Reuse only the team, never its profile."""
    run("codesign","--verify","--deep","--strict",app)
    extensions = list((app/"PlugIns").glob("*.appex"))
    if len(extensions) != 1:
        raise ValueError("Missing or unexpected widget")
    teams, deadlines = set(), []
    for product, bundle in zip([app, extensions[0]], bundles):
        info = plistlib.loads((product/"Info.plist").read_bytes())
        profile = plistlib.loads(run("security","cms","-D","-i",product/"embedded.mobileprovision"))
        team, = profile["TeamIdentifier"]
        if not re.fullmatch(r"[A-Z0-9]{10}", team) or udid not in profile.get("ProvisionedDevices", []):
            raise ValueError("Signing team or device mismatch")
        identifier = profile["Entitlements"]["application-identifier"]
        allowed = {prefix+"."+name for prefix in profile["ApplicationIdentifierPrefix"] for name in (bundle, "*")}
        if info["CFBundleIdentifier"] != bundle or identifier not in allowed:
            raise ValueError("App identifier mismatch")
        teams.add(team)
        deadlines.append(profile["ExpirationDate"].replace(tzinfo=timezone.utc))
    team, = teams
    return team, min(deadlines)

def show_guide():
    print("在 Xcode 选择真实 iPhone，在 Xuyu 和 XuyuQuick 的 Signing & Capabilities 中选择同一 Team，再按 ⌘R。")
    print("首次安装请按苹果提示在本人设备上完成登录、信任和开发者模式确认。普通个人团队通常需每 7 天重新安装。")

def main():
    parser=argparse.ArgumentParser()
    actions = parser.add_mutually_exclusive_group()
    actions.add_argument("--install",action="store_true",help="Sign and install to the sole connected, trusted iPhone.")
    actions.add_argument("--build-only",action="store_true",help="Build and verify signatures without changing the phone.")
    args=parser.parse_args()
    if not (XCODE/"usr/bin/xcodebuild").exists():
        print("请先在 App Store 安装 Xcode 并完成首次启动。")
        return 2
    main_target,widget=target("Xuyu"),target("XuyuQuick")
    team = main_target.get("DEVELOPMENT_TEAM","").strip()
    widget_team = widget.get("DEVELOPMENT_TEAM","").strip()
    bundles = main_target["PRODUCT_BUNDLE_IDENTIFIER"], widget["PRODUCT_BUNDLE_IDENTIFIER"]
    devices = phones(bundles)
    previous_expiry = None
    if not team and not widget_team and len(devices)==1 and APP.is_dir():
        try:
            team, expiry = signed_build(APP, devices[0][0], bundles)
            widget_team = team
            previous_expiry = expiry
            print("沿用本机同一部 iPhone 上次构建的团队，原描述文件到期时间",expiry.astimezone().strftime("%Y-%m-%d %H:%M %Z"))
        except (subprocess.SubprocessError, OSError, KeyError, ValueError, plistlib.InvalidFileException):
            print("未能匹配上次签名的应用、小组件和手机，请在 Xcode 中选择团队。")
    same = team and team == widget_team
    signing = run("security","find-identity","-v","-p","codesigning")
    valid = b'"Apple Development:' in signing or b'"iPhone Developer:' in signing
    print("已连接并信任的真实 iPhone",len(devices),"台")
    print("工程签名团队", "两个目标一致" if same else "尚未选择或不一致")
    print("开发签名证书", "已检测到" if valid else "未检测到")
    if len(devices) != 1 or not same or not valid:
        if not devices: print("已配对的手机请先解锁并连接同一 Wi-Fi。若仍无法连接，请用数据线连接并确认信任。")
        if len(devices)>1: print("检测到多部 iPhone，请在 Xcode 中指定目标设备。")
        show_guide()
        if args.install:
            subprocess.run(["open","-a",str(XCODE.parent.parent),str(PROJECT)],check=True)
        return 2
    if not args.install and not args.build_only:
        print("具备构建前提。本次只检查，没有签名或安装。")
        return 0
    udid,device=devices[0]
    if args.install and lock_state(device):
        print("手机已锁定。请解锁后重试，原应用未改动。")
        return 2
    dest=SIGNED
    dest.mkdir(exist_ok=True,parents=True)
    print("正在通过 Xcode 构建须臾，并按需向 Apple 更新描述文件。")
    # Free-team device registration can expire along with the provisioning
    # profile. Only a user-requested install for the verified prior device
    # may ask Xcode to restore that registration.
    registration = []
    if args.install and previous_expiry is not None:
        registration = ["-allowProvisioningDeviceRegistration"]
        print("如同一部手机的开发注册已过期，Xcode 会按需向 Apple 重新注册该设备。")
    log=dest/"build.log"
    with log.open("w") as out:
        os.chmod(log,0o600)
        code=subprocess.call(["xcodebuild","-project",str(PROJECT),"-scheme","Xuyu","-configuration","Release",
            "-destination","platform=iOS,id="+udid,"-derivedDataPath",str(dest),"-allowProvisioningUpdates", *registration,
            "DEVELOPMENT_TEAM="+team,"CODE_SIGN_STYLE=Automatic","CODE_SIGN_IDENTITY=Apple Development","build"],stdout=out,stderr=out)
    if code:
        print("构建尚未通过。请在 Xcode 核对描述文件和签名设置。日志位于",log)
        show_guide()
        if args.install:
            subprocess.run(["open","-a",str(XCODE.parent.parent),str(PROJECT)],check=True)
        return 1
    actual_team, expiry = signed_build(APP, udid, bundles)
    if actual_team != team or expiry <= datetime.now(timezone.utc):
        print("签名团队不一致或描述文件过期，已停止安装。")
        return 1
    print("须臾和小组件签名通过，有效至",expiry.astimezone().strftime("%Y-%m-%d %H:%M %Z"))
    if previous_expiry is not None and expiry <= previous_expiry:
        print("与上次本机构建相比，签名有效期没有延长。")
    if not args.install:
        print("仅完成构建和验证，没有安装或启动。")
        return 0
    if lock_state(device):
        print("手机已锁定。请解锁后重试，原应用未改动。")
        return 2
    print("正在向已连接的 iPhone 安装须臾。")
    run("xcrun","devicectl","device","install","app","--device",device,APP,timeout=180)
    print("安装已完成。正在打开应用。")
    run("xcrun","devicectl","device","process","launch","--device",device,bundles[0],timeout=45)
    print("已请求启动。进入两端的「设备」，可用附近同步或选择同一个云盘目录。")
    return 0

if __name__ == "__main__":
    try:
        sys.exit(main())
    except (subprocess.SubprocessError, OSError, ValueError, KeyError, StopIteration) as exc:
        print("未能确认设备或构建结果，请在 Xcode 核对。",type(exc).__name__)
        sys.exit(1)
