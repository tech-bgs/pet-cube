"""제자리 걷기 영상에서 발걸음이 가장 매끄럽게 이어지는 한 주기를 찾는다.

걷기 영상을 그대로 반복하면 끝에서 처음으로 넘어갈 때 튀어서 절뚝거리는 것처럼 보인다.
모든 장면끼리 비교해서 '끝 다음에 처음이 와도 가장 덜 튀는' 구간을 고른다.
고른 구간은 여러 번 이어 붙여서, 화면을 다 지나갈 때까지 처음으로 돌아가지 않게 쓴다
(짧은 영상을 반복하면 맥이 다시 틀 때 잠깐 멈춰서 미끄러지는 것처럼 보인다).

사용법: python3 find_walk_loop.py walk_in_place.mp4
출력 예: "69→101 (1.33초)" → make_alpha.sh에 시작 69/24초, 길이 32/24초를 준다.
"""
import subprocess, sys

src = sys.argv[1]
W, H = 96, 54
raw = subprocess.run(["ffmpeg", "-v", "error", "-i", src, "-vf", f"fps=24,scale={W}:{H},format=gray",
                      "-f", "rawvideo", "-"], capture_output=True).stdout
n = len(raw) // (W * H)
fr = [raw[i * W * H:(i + 1) * W * H] for i in range(n)]


def diff(a, b):
    A, B = fr[a], fr[b]
    return sum((A[k] - B[k]) ** 2 for k in range(0, W * H, 2))


# 앞부분 1/3은 제자리로 자리 잡는 동안 앞으로 밀려가는 경우가 많아서 뺀다
cands = sorted((diff(i, j), i, j) for i in range(n // 3, n - 24) for j in range(i + 24, min(n, i + 90)))
for v, i, j in cands[:5]:
    print(f"{i}→{j} ({(j - i) / 24:.2f}초)  시작 {i / 24:.3f}초, 길이 {(j - i) / 24:.3f}초  차이 {v}")
