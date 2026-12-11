#!/usr/bin/env python3
"""Export the Android build inputs from a committed release revision."""

import argparse
import io
from pathlib import Path
import shutil
import subprocess
import tarfile


ROOT = Path(__file__).resolve().parents[2]
LICENSE = "Packages/ChessEngine/Sources/CStockfish/stockfish/Copying.txt"
INPUTS = (
    "Android",
    "Packages/ChessCore",
    "Packages/ChessVision/Package.swift",
    "Packages/ChessVision/Sources",
    "Packages/ChessVision/Tests",
    "Packages/ChessVision/ModelSource/PieceClassifier.json",
    "Packages/ChessVision/ModelSource/PieceClassifier.mlpackage",
    "Packages/ChessEngine/README.md",
    "Packages/ChessEngine/Sources",
    "Packages/ChessEngine/patches",
    "Packages/ChessEngine/scripts",
    "App/Resources/Fonts/NotoSansSymbols2-Regular.ttf",
    "App/Resources/Fonts/NotoSansSymbols2-OFL.txt",
    "App/Resources/Fonts/OleoScript-OFL.txt",
    "App/Resources/Assets.xcassets/HomeWordmark.imageset",
    "design/wordmark.svg",
    "design/fonts/IBMPlexSans-Variable.ttf",
    "design/fonts/IBMPlexSans-OFL.txt",
    "TestData/synthetic/synth_00011.png",
)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("revision", help="Git revision used to build the release")
    parser.add_argument("output", type=Path, help="new directory for the source snapshot")
    args = parser.parse_args()
    revision = subprocess.check_output(
        ["git", "rev-parse", "--verify", f"{args.revision}^{{commit}}"], cwd=ROOT, text=True
    ).strip()
    source = subprocess.check_output(["git", "archive", revision, *INPUTS], cwd=ROOT)
    args.output.mkdir(parents=True)
    with tarfile.open(fileobj=io.BytesIO(source)) as archive:
        archive.extractall(args.output, filter="data")
    shutil.copyfile(args.output / LICENSE, args.output / "LICENSE")
    (args.output / "README.md").write_text(
        "# Chess Best Next Move for Android\n\n"
        "See [Android/README.md](Android/README.md) for build instructions, "
        "the privacy policy, and distribution details.\n\n"
        "The app and Stockfish are distributed under the "
        "[GNU General Public License version 3](LICENSE).\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
