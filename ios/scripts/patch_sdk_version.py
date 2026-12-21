#!/usr/bin/env python3
"""把主程序 LC_BUILD_VERSION 的 sdk 字段 patch 成 26.0，启用真原生液态玻璃。

背景（4.6.0）：
- iOS 26 液态玻璃底栏按主程序「linked-on-or-after」SDK 版本决定：
  sdk >= 26.0 时系统 TabView 自动是悬浮液态玻璃 + 放大镜胶囊；
  sdk < 26.0 时是普通底栏。MiraPlay 是 App Store 原生安装、新 SDK 构建，
  所以玻璃正常且不闪退。
- mybox 在 Zeus/zContainer 容器里跑：4.1.0/4.4.0/4.5.0 用 macos-26 /
  Xcode 26.6（sdk 26.5）全工程重编后，进首页即闪退；4.2.0 旧 SDK
  （macos-15 / Xcode 16.4，sdk 18.5）+ 系统 TabView 不闪退，只是普通底栏。
- 本脚本走中间路线：旧 SDK 编译（工具链/KSPlayer 都是 4.2.0 验证过
  不闪退的那套），构建后只原地改主程序 Mach-O 里 4 字节 sdk 版本戳
  18.5 -> 26.0。系统据此给真原生液态玻璃，代码与链接库一字不动。
  原地 patch 不改变文件大小、不增删 load command，不会像 vtool
  -set-build-version 那样引入重复 LC_RPATH。包本来未签名（Zeus 重签），
  patch 不影响签名流程。

护栏：如果 sdk 已经 > 26.0（说明误用了 macos-26 新 SDK 构建），直接
报错让 CI 失败，绝不产出会闪退的包。sdk 恰好 26.0 视为已 patch
（增量构建重复执行），直接通过。
"""
import struct
import sys

LC_BUILD_VERSION = 0x32
PLATFORM_IOS = 2
TARGET_SDK = (26 << 16)  # 26.0.0


def fmt(v):
    return f"{v >> 16}.{(v >> 8) & 0xFF}.{v & 0xFF}"


def patch_slice(data, base, label):
    magic = struct.unpack_from("<I", data, base)[0]
    if magic != 0xFEEDFACF:  # MH_MAGIC_64 little-endian
        raise SystemExit(f"{label}: 不是 Mach-O 64 (magic={magic:#x})，拒绝 patch")
    ncmds = struct.unpack_from("<I", data, base + 16)[0]
    off = base + 32
    rpath_count = 0
    patched = False
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmdsize < 8:
            raise SystemExit(f"{label}: load command 尺寸异常，拒绝 patch")
        if cmd == 0x8000001C:  # LC_RPATH
            rpath_count += 1
        if cmd == LC_BUILD_VERSION:
            platform, minos, sdk, _ntools = struct.unpack_from("<IIII", data, off + 8)
            print(f"{label}: platform={platform} minos={fmt(minos)} sdk={fmt(sdk)}")
            if platform != PLATFORM_IOS:
                raise SystemExit(f"{label}: platform 不是 iOS，拒绝 patch")
            if sdk == TARGET_SDK:
                print(f"{label}: sdk 已是 26.0.0（已 patch），跳过")
                patched = True
            elif sdk > TARGET_SDK:
                raise SystemExit(
                    f"{label}: sdk={fmt(sdk)} > 26.0，说明用了新 SDK 构建"
                    "（macos-26/Xcode 26），该包在容器里进首页闪退，"
                    "拒绝出包。请把 workflow 改回 macos-15（旧 SDK）再构建。"
                )
            else:
                struct.pack_into("<I", data, off + 16, TARGET_SDK)
                # 回读验证：只动 sdk 字段，minos/platform 不变
                p2, m2, s2, _ = struct.unpack_from("<IIII", data, off + 8)
                assert (p2, m2, s2) == (platform, minos, TARGET_SDK), "回读验证失败"
                print(f"{label}: sdk {fmt(sdk)} -> 26.0.0，minos {fmt(minos)} 不变")
                patched = True
        off += cmdsize
    print(f"{label}: LC_RPATH x{rpath_count}（原地 patch，未增删）")
    if not patched:
        raise SystemExit(f"{label}: 没找到 LC_BUILD_VERSION，拒绝出包")


def main():
    if len(sys.argv) != 2:
        raise SystemExit("用法: patch_sdk_version.py <主程序路径>")
    path = sys.argv[1]
    with open(path, "rb") as f:
        original = f.read()
    data = bytearray(original)
    magic_be = struct.unpack_from(">I", data, 0)[0]
    if magic_be == 0xCAFEBABE:  # fat binary
        narch = struct.unpack_from(">I", data, 4)[0]
        for i in range(narch):
            offset = struct.unpack_from(">I", data, 8 + i * 20 + 8)[0]
            patch_slice(data, offset, f"slice{i}")
    else:
        patch_slice(data, 0, "主程序")
    assert len(data) == len(original), "文件大小被改变，拒绝写入"
    # load commands 都在文件头 64KB 内；其余部分必须逐字节不变（C 速度整段比）
    assert original[65536:] == bytes(data[65536:]), "文件头以外被改动，拒绝写入"
    diff = sum(1 for a, b in zip(original[:65536], data[:65536]) if a != b)
    print(f"共改动 {diff} 字节（仅 sdk 版本戳），文件大小不变 {len(data)}")
    if diff > 4:
        raise SystemExit("改动字节数异常，拒绝写入")
    with open(path, "wb") as f:
        f.write(data)
    print("patch 完成：真原生液态玻璃已启用（sdk 26.0）")


if __name__ == "__main__":
    main()
