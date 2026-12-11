#!/usr/bin/env python3
"""Cross-compile the existing Swift recognition code and vendored Stockfish."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess


ROOT = Path(__file__).resolve().parents[2]
NATIVE = ROOT / "Android/native"
STOCKFISH = ROOT / "Packages/ChessEngine/Sources/CStockfish"
SWIFT_SDK = "swift-6.4.3-RELEASE_android"
API_LEVEL = "26"
ARCHITECTURES = {"arm64-v8a": "aarch64", "x86_64": "x86_64"}
SYSTEM_LIBRARIES = {"libandroid.so", "libc.so", "libdl.so", "liblog.so", "libm.so", "libz.so",
                    "libjnigraphics.so", "libmediandk.so"}


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def read(*args, **kwargs):
    return subprocess.check_output(args, text=True, **kwargs).strip()


def toolchain():
    swift = os.environ.get("CHESS_ANDROID_SWIFT", "swift")
    if "swift-6.4.3-RELEASE" not in read(swift, "--version"):
        raise SystemExit("Set CHESS_ANDROID_SWIFT to the Swift.org 6.4.3 toolchain binary.")
    ndk_env = os.environ.get("ANDROID_NDK_HOME")
    if not ndk_env:
        raise SystemExit("Set ANDROID_NDK_HOME to the Android NDK r30 directory.")
    ndk = Path(ndk_env).resolve()
    properties = (ndk / "source.properties").read_text()
    if not re.search(r"^Pkg.Revision\s*=\s*30\.", properties, flags=re.MULTILINE):
        raise SystemExit("Use Android NDK r30.")
    tools, = (ndk / "toolchains/llvm/prebuilt").glob("*/bin")
    sdk_default = Path.home() / (
        "Library/org.swift.swiftpm/swift-sdks" if platform.system() == "Darwin" else ".swiftpm/swift-sdks"
    )
    sdk_dir = Path(os.environ.get("CHESS_ANDROID_SWIFT_SDKS", sdk_default))
    sdk = sdk_dir / f"{SWIFT_SDK}.artifactbundle/swift-android"
    headers = sdk / "ndk-sysroot/usr/include"
    if not headers.is_dir():
        raise SystemExit(f"Run the installed Swift SDK's scripts/setup-android-sdk.sh with ANDROID_NDK_HOME set.")
    return swift, tools, sdk_dir, sdk


def build(output, abis):
    swift, tools, sdk_dir, sdk = toolchain()
    source = STOCKFISH / "stockfish/src"
    bridge = STOCKFISH / "bridge"
    include = STOCKFISH / "include"
    sources = sorted(
        path for path in source.rglob("*.cpp") if path.name != "main.cpp"
        and "universal" not in path.relative_to(source).parts
    ) + [bridge / "sf_bridge.cpp", NATIVE / "jni.cpp"]
    work = output.parent / "native-work"
    for abi in abis:
        arch = ARCHITECTURES[abi]
        triple = f"{arch}-unknown-linux-android"
        options = ("--package-path", NATIVE, "--scratch-path", work / f"swift-{abi}",
                   "--swift-sdks-path", sdk_dir, "--swift-sdk", SWIFT_SDK, "--triple", triple + API_LEVEL,
                   "-Xlinker", "-z", "-Xlinker", "max-page-size=16384", "-c", "release",
                   "--product", "ChessAndroid")
        run(swift, "build", *options)
        swift_library = Path(read(swift, "build", *options, "--show-bin-path")) / "libChessAndroid.so"

        destination = output / abi
        destination.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(swift_library, destination / swift_library.name)
        objects = work / f"objects-{abi}"
        objects.mkdir(parents=True, exist_ok=True)
        options = (f"--target={triple}{API_LEVEL}", "-std=c++17", "-O3", "-DNDEBUG", "-fPIC",
                   "-include", bridge / "sf_build_config.h", "-I", source, "-I", include)

        def compile_one(entry):
            index, path = entry
            target = objects / f"{index:02d}-{path.stem}.o"
            run(tools / "clang++", *options, "-c", path, "-o", target)
            return target

        with ThreadPoolExecutor(max_workers=min(8, os.cpu_count() or 1)) as workers:
            files = list(workers.map(compile_one, enumerate(sources)))
        jni = destination / "libchessjni.so"
        run(tools / "clang++", f"--target={triple}{API_LEVEL}", "-shared", "-Wl,-z,max-page-size=16384", "-Wl,--no-undefined",
            "-Wl,-soname,libchessjni.so", *files, "-L", destination, "-lChessAndroid", "-llog", "-o", jni)

        runtimes = {path.name: path for path in (sdk / f"swift-resources/usr/lib/swift-{arch}").rglob("*.so")}
        cxx = tools.parent / "sysroot/usr/lib" / f"{arch}-linux-android/libc++_shared.so"
        runtimes[cxx.name] = cxx
        pending = [jni, destination / swift_library.name]
        packaged = {path.name for path in pending}
        while pending:
            binary = pending.pop()
            for name in re.findall(r"NEEDED.*?\[([^\]]+)\]", read(tools / "llvm-readelf", "-d", binary)):
                if name in SYSTEM_LIBRARIES or name in packaged:
                    continue
                dependency = destination / name
                shutil.copyfile(runtimes[name], dependency)
                packaged.add(name)
                pending.append(dependency)
        for name in sorted(packaged):
            run(tools / "llvm-strip", "--strip-unneeded", destination / name)
        print(f"{abi}: {', '.join(sorted(packaged))}", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--abis", nargs="+", choices=ARCHITECTURES, default=list(ARCHITECTURES))
    args = parser.parse_args()
    build(args.output.resolve(), args.abis)
