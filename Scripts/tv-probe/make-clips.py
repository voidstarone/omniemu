#!/usr/bin/env python3
"""Encodes the test clips with the Mac's hardware encoder and packs them, one record per frame."""
import json, pathlib, struct, subprocess, sys, tempfile

TESTS = [  # name, codec id, encoder, width, height, frames per second, bit rate
    ("h264-1080p60", 1, "h264", 1920, 1080, 60, "25M"),
    ("hevc-1080p60", 2, "hevc", 1920, 1080, 60, "25M"),
    ("h264-1440p120", 1, "h264", 2560, 1440, 120, "50M"),
    ("hevc-1440p120", 2, "hevc", 2560, 1440, 120, "50M"),
]

SECONDS = 4

def is_flash(frame, fps):  # a quarter second in the middle of every second, well away from the key frame
    return fps // 2 <= frame % fps < fps * 3 // 4

def encode(codec, w, h, fps, rate, frames, path):
    square = f"x={w*160//1920}:y={h*240//1080}:w={w*700//1920}:h={h*600//1080}:t=fill"
    # Moving, noisy picture for realistic frame sizes, with the square that flashes.
    picture = (f"testsrc2=s={w}x{h}:r={fps},noise=alls=12:allf=t,"
               f"drawbox={square}:color=black,"
               f"drawbox={square}:color=white:enable='between(mod(n,{fps}),{fps//2},{fps*3//4-1})'")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", picture, "-frames:v", str(frames),
                    "-pix_fmt", "yuv420p", "-c:v", f"{codec}_videotoolbox", "-realtime", "1", "-bf", "0",
                    "-g", "9999", "-b:v", rate, "-f", codec, str(path)], check=True)

def frames_of(path, codec):
    info = json.loads(subprocess.run(
        ["ffprobe", "-v", "error", "-f", codec, "-show_entries", "packet=pos,size,flags:stream=has_b_frames",
         "-of", "json", str(path)], check=True, capture_output=True).stdout)
    assert info["streams"][0]["has_b_frames"] == 0, "the stream would make the decoder hold frames back"
    data = path.read_bytes()
    starts = [int(p["pos"]) for p in info["packets"]] + [len(data)]
    assert starts[0] == 0 and starts == sorted(starts)
    keys = [i for i, p in enumerate(info["packets"]) if "K" in p["flags"]]
    assert keys == [0], f"unexpected key frames {keys}"
    return [data[a:b] for a, b in zip(starts, starts[1:])]

def main(out):
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for name, codec_id, codec, w, h, fps, rate in TESTS:
            raw, count = pathlib.Path(tmp) / name, fps * SECONDS
            encode(codec, w, h, fps, rate, count, raw)
            frames = frames_of(raw, codec)
            assert len(frames) == count, (name, len(frames), count)
            packed = b"TVP1" + struct.pack("<5I", w, h, fps, codec_id, count)
            for i, frame in enumerate(frames):
                packed += struct.pack("<I", len(frame) | (0x80000000 if is_flash(i, fps) else 0)) + frame
            (out / f"{name}.tvp").write_bytes(packed)
            sizes = [len(f) for f in frames]
            first = [sizes[i] // 1000 for i in range(count) if is_flash(i, fps) and not is_flash(i - 1, fps)]
            print(f"{name}: key frame {sizes[0]//1000} KB, others average {sum(sizes[1:])//(count-1)//1000} KB, flash frames {first} KB")

main(pathlib.Path(sys.argv[1]))
