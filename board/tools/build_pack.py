"""내 반려동물 동작 영상으로 보드(모니펫, Waveshare ESP32-S3-Touch-AMOLED-1.64)용 얼굴 묶음을 만든다.

준비:
  clips/ 폴더에 아래 이름의 영상(검은 배경, 16:9)과 자세 사진 3장을 넣는다.
    stand.png  서 있는 기본 자세 (서서 숨쉬기 영상의 첫 장면)
    sit.png    앉아 있는 자세
    lie.png    누워 자는 자세 (lie_down 영상의 마지막 장면)
    stand_breathe.mp4  서서 숨쉬기      tail_wag.mp4   꼬리 흔들기     head_tilt.mp4  고개 갸웃
    sit_down.mp4       앉기(서→앉음)     sit_rest.mp4   앉아서 쉬기     stand_up.mp4   일어서기(앉음→서)
    lie_down.mp4       돌고 누워 잠들기   wake_up.mp4    자다 깨서 일어서기
    paw.mp4            손 주기           lie_flat.mp4   엎드렸다 일어나기
    jump.mp4           점프              greet.mp4      폴짝폴짝 반기기
    walk_out.mp4       오른쪽으로 걸어 나가기   walk_in.mp4  왼쪽에서 걸어 들어오기
    run_to_me.mp4      멀리서 달려와 화면으로 뛰어들기 (끝에 튀어나가는 효과 포함)
  firmware-taby 저장소(커밋 e7051ac)의 assets/amoled-1.64 폴더 (카탈로그 틀로만 쓴다)

사용법:
  python3 build_pack.py --clips clips --base firmware-taby/assets/amoled-1.64 --out pet_assets.bin [--cube]
  --cube: 크리스탈(빔스플리터) 큐브는 좌우가 뒤집혀 보여서, 장면을 미리 좌우로 뒤집는다.

보드에 넣기 (보드 프로그램은 ../firmware/pet_firmware.bin):
  esptool.py --chip esp32s3 --port /dev/cu.usbmodemXXXX --baud 921600 write_flash 0x40000 pet_firmware.bin 0x440000 pet_assets.bin

장치에 보내는 신호 (시리얼, 줄 끝 \\n): "동작>다음동작" = 동작을 한 번 하고 다음 동작으로.
  예: "thumbs_up>idle_01_loop" = 손 주고 다시 서 있기. 신호표는 README에 있다.
"""
import argparse, hashlib, json, shutil, subprocess, sys, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
W, H, FPS, COLORS = 456, 280, 8, 32
LIMIT_MB = 10.5  # 보드 얼굴 영역(0xbc0000)에 들어가는 대략의 한계

# 서 있는 동안 반복되는 장면 순서
IDLE = ["stand_breathe", "tail_wag", "head_tilt"]

# 보드의 자리 이름(원래 모니펫 표정 자리를 빌려 씀): 들어갈 장면들
SLOTS = {
    "idle_01_loop": IDLE,               # 서 있기 (반복)
    "perfect_day_01": ["sit_down"],     # 앉기 (한 번)
    "relaxing_01_loop": ["sit_rest"],   # 앉아 있기 (반복)
    "perfect_day_02": ["stand_up"],     # 일어서기 (한 번)
    "relaxing_couch_in": ["lie_down"],  # 돌고 누워 잠들기 (한 번)
    "sleeping_loop": ["sleep_still"],   # 누운 채 가만히 (반복)
    "calendar_in": ["wake_up"],         # 자다 깨서 일어서기 (한 번)
    "startup": ["walk_in"],             # 걸어 들어오기 (한 번)
    "break_start": ["walk_out"],        # 걸어 나가기 (한 번)
    "day_planned": ["run_to_me"],       # 달려와 뛰어들기 (한 번)
    "listening_in": ["head_tilt"],      # 모르는 말에 갸웃 (한 번)
    "thumbs_up": ["paw"],               # 손 (한 번)
    "blush": ["lie_flat"],              # 엎드려 (한 번)
    "trophy": ["jump"],                 # 점프 (한 번)
    "wow": ["greet"],                   # 반기기 (한 번)
}

# 각 장면이 어느 자세에서 시작하고 끝나는지. 장면이 바뀔 때 튀지 않게 그 자세와 가장 닮은 순간에서 자른다.
# None = 맞추지 않음 (빈 화면에서 시작하거나 화면 밖으로 사라지는 장면)
POSE = {
    "walk_out": ("stand", None), "walk_in": (None, "stand"), "run_to_me": (None, None),
    "sit_down": ("stand", "sit"), "sit_rest": ("sit", "sit"), "stand_up": ("sit", "stand"),
    "lie_down": ("stand", None), "sleep_still": ("lie", "lie"), "wake_up": (None, "stand"),
}
SEARCH = 1.2   # 처음·끝 이 시간 안에서 기본 자세와 가장 닮은 순간을 찾는다
CLOSE = 30.0   # 이 정도(PSNR dB) 이상 닮으면 섞지 않고 바로 잇는다
XF = 0.125     # 많이 다르면 딱 한 장면만 섞는다 (길게 섞으면 두 마리로 겹쳐 보인다)


def run(cmd):
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"실패: {' '.join(map(str, cmd))}\n{r.stderr[-2000:]}")


def duration(path):
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration",
                        "-of", "csv=p=0", str(path)], capture_output=True, text=True)
    return float(r.stdout.strip())


def best_match(src, still, t0, t1):
    """src의 t0~t1 사이에서 still과 가장 닮은 순간과 그 닮은 정도(dB)."""
    r = subprocess.run(["ffmpeg", "-v", "error", "-ss", f"{t0:.3f}", "-t", f"{t1 - t0:.3f}", "-i", str(src),
                        "-loop", "1", "-i", str(still), "-filter_complex",
                        "[0]fps=24,scale=160:90,format=rgb24[a];[1]scale=160:90,format=rgb24[b];"
                        "[a][b]psnr=stats_file=-:shortest=1", "-f", "null", "-"],
                       capture_output=True, text=True)
    best = (t0, 0.0)
    for line in r.stdout.splitlines():
        parts = dict(kv.split(":", 1) for kv in line.split() if ":" in kv)
        if "psnr_avg" in parts and "n" in parts:
            v = float(parts["psnr_avg"]) if parts["psnr_avg"] != "inf" else 99.0
            if v > best[1]:
                best = (t0 + (int(parts["n"]) - 1) / 24, v)
    return best


def segment(clips, name, out, cube):
    src = clips / f"{name}.mp4"
    if not src.exists():
        sys.exit(f"영상이 없어요: {src}")
    d = duration(src)
    sp, ep = POSE.get(name, ("stand", "stand"))
    start = clips / f"{sp}.png" if sp else None
    end = clips / f"{ep}.png" if ep else None
    ts, te, sv, ev = 0.0, d, 99.0, 99.0
    if start is not None:
        ts, sv = best_match(src, start, 0, min(SEARCH, d / 3))
    if end is not None:
        te, ev = best_match(src, end, max(d - SEARCH, d * 2 / 3), d)
        te += 1 / 24
    blend_s, blend_e = start is not None and sv < CLOSE, end is not None and ev < CLOSE
    print(f"  {name}: {ts:.2f}~{te:.2f}초 사용 (시작 닮음 {sv:.0f}dB, 끝 닮음 {ev:.0f}dB)")
    cmd = ["ffmpeg", "-v", "error", "-y"]
    for still, on in ((start, blend_s), (end, blend_e)):
        if on:
            cmd += ["-loop", "1", "-t", str(XF + 0.05), "-framerate", "24", "-i", still]
    cmd += ["-ss", f"{ts:.3f}", "-t", f"{te - ts:.3f}", "-i", src]
    norm = "fps=24,scale=854:480,format=yuv420p,setsar=1"
    fc, idx = [], 0
    if blend_s:
        fc.append(f"[{idx}]{norm}[s]"); idx += 1
    if blend_e:
        fc.append(f"[{idx}]{norm}[e]"); idx += 1
    fc.append(f"[{idx}]{norm}[c]")
    cur, length = "[c]", te - ts
    if blend_s:
        fc.append(f"[s]{cur}xfade=transition=fade:duration={XF}:offset=0.05[c1]"); cur, length = "[c1]", length + 0.05
    if blend_e:
        fc.append(f"{cur}[e]xfade=transition=fade:duration={XF}:offset={length - XF:.3f}[c2]"); cur = "[c2]"
    # 16:9 가운데를 화면 비율(456:280)로 잘라 줄인다. 큐브용이면 좌우를 뒤집는다.
    fc.append(f"{cur}crop='min(iw,ih*{W}/{H})':ih,fps={FPS},scale={W}:{H}:flags=lanczos,setsar=1"
              + (",hflip" if cube else "") + "[v]")
    cmd += ["-filter_complex", ";".join(fc), "-map", "[v]", "-an", "-c:v", "libx264", "-crf", "14",
            "-pix_fmt", "yuv420p", out]
    run(cmd)


def make_gif(seg_files, out, once):
    lst = out.with_suffix(".txt")
    lst.write_text("".join(f"file '{p}'\n" for p in seg_files))
    # 보드 화면은 케이스 안에서 가로로 놓여서 90도 돌려 저장한다(transpose=1).
    # 한 번 재생 자리는 반복 표시 없이(-loop -1): 무한 반복이면 보드가 다음 장면으로 안 넘어간다.
    run(["ffmpeg", "-v", "error", "-y", "-f", "concat", "-safe", "0", "-i", lst, "-filter_complex",
         f"transpose=1,split[a][b];[a]palettegen=max_colors={COLORS}:stats_mode=full[p];"
         f"[b][p]paletteuse=dither=none:diff_mode=rectangle", "-loop", "-1" if once else "0", out])


def main():
    ap = argparse.ArgumentParser(description="내 반려동물 보드 얼굴 묶음 만들기")
    ap.add_argument("--clips", required=True, type=Path, help="동작 영상과 자세 사진 폴더")
    ap.add_argument("--base", required=True, type=Path, help="firmware-taby/assets/amoled-1.64 폴더")
    ap.add_argument("--out", default=Path("pet_assets.bin"), type=Path)
    ap.add_argument("--cube", action="store_true", help="크리스탈 큐브용 (좌우 뒤집기)")
    a = ap.parse_args()
    clips = a.clips.resolve()

    tmp = Path(tempfile.mkdtemp(prefix="pet_pack_"))
    pack = tmp / "pack"
    shutil.copytree(a.base, pack)
    cat = json.loads((pack / "catalog.json").read_text())
    policy = {it["id"]: it["loop_policy"] for it in cat["animations"]}

    # 누운 채 가만히: 누운 자세 사진을 2초짜리 영상으로
    if not (clips / "sleep_still.mp4").exists():
        run(["ffmpeg", "-v", "error", "-y", "-loop", "1", "-t", "2", "-framerate", "24", "-i", clips / "lie.png",
             "-vf", "scale=854:480,format=yuv420p", "-c:v", "libx264", "-crf", "16", clips / "sleep_still.mp4"])

    names = sorted({n for v in SLOTS.values() for n in v})
    for n in names:
        segment(clips, n, tmp / f"seg_{n}.mp4", a.cube)

    gifs = {}
    for slot, ns in SLOTS.items():
        out = tmp / f"{slot}.gif"
        make_gif([tmp / f"seg_{n}.mp4" for n in ns], out, policy.get(slot) == "play_once")
        gifs[slot] = out.read_bytes()
        print(f"{slot}: {', '.join(ns)}, {len(gifs[slot]) // 1024}KB")

    # 빈 화면 (맥 화면으로 나가 있는 동안). 신호 이름 "square"
    run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", f"color=black:s={H}x{W}", "-frames:v", "1",
         tmp / "empty.gif"])
    gifs["square"] = (tmp / "empty.gif").read_bytes()
    # 안 쓰는 자리는 정지 사진 하나를 같이 쓴다 (자리마다 넣으면 1MB 넘게 든다)
    run(["ffmpeg", "-v", "error", "-y", "-i", tmp / "seg_stand_breathe.mp4", "-frames:v", "1", "-filter_complex",
         "transpose=1,split[a][b];[a]palettegen=max_colors=12[p];[b][p]paletteuse=dither=none", tmp / "still.gif"])
    still = (tmp / "still.gif").read_bytes()
    shared = "a/pet_still.gif"
    (pack / shared).write_bytes(still)

    moved = {}
    for it in cat["animations"]:
        if it["id"] in gifs:
            data = gifs[it["id"]]
            (pack / it["relative_path"]).write_bytes(data)
        else:
            data = still
            (pack / it["relative_path"]).unlink(missing_ok=True)
            moved[it["id"]] = it["relative_path"] = shared
        it["byte_length"], it["sha256"] = len(data), hashlib.sha256(data).hexdigest()
    (pack / "catalog.json").write_text(json.dumps(cat, ensure_ascii=False, indent=2) + "\n")
    cb = (pack / "catalog.json").read_bytes()
    man = json.loads((pack / "manifest.json").read_text())
    for m in man.get("animations", []):
        if m["id"] in moved:
            m["relative_path"] = moved[m["id"]]
    man["catalog"]["byte_length"], man["catalog"]["sha256"] = len(cb), hashlib.sha256(cb).hexdigest()
    (pack / "manifest.json").write_text(json.dumps(man, ensure_ascii=False, separators=(",", ":")))

    total = sum(p.stat().st_size for p in pack.rglob("*") if p.is_file()) / 1e6
    print(f"묶음 전체 {total:.2f}MB (한계 약 {LIMIT_MB}MB)")
    if total > LIMIT_MB:
        print("너무 커요. 영상 길이를 줄이거나, 이 파일 위쪽의 FPS·COLORS를 낮춰 보세요.")
    run([sys.executable, HERE / "spiffsgen.py", "0xbc0000", pack, a.out, "--page-size=256",
         "--obj-name-len=32", "--meta-len=4", "--use-magic", "--use-magic-len"])
    shutil.copy(tmp / "idle_01_loop.gif", a.out.with_name(a.out.stem + "_idle_preview.gif"))
    print(f"완료: {a.out}")


if __name__ == "__main__":
    main()
