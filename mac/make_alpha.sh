#!/bin/zsh
# 검은 배경 동작 영상을 맥 화면용 투명 배경 영상(ProRes 4444)으로 바꾼다.
# 털 가장자리는 밝기로 부드럽게 빼고, 검은 코·눈이 같이 지워지지 않게
# 맥 내장 Vision 피사체 마스크(subject_mask)로 몸 안쪽을 채운다.
#
# 사용법: ./make_alpha.sh 입력.mp4 출력.mov [가로 픽셀, 기본 600] [시작 초] [길이 초]
#   예) 걷기:  ./make_alpha.sh walk_in_place.mp4 walk_alpha.mov 600 2.875 1.333
#   예) 반기기: ./make_alpha.sh greet_front.mp4 greet_alpha.mov 960
set -e
cd "$(dirname "$0")"
IN="$1"; OUT="$2"; WIDTH="${3:-600}"; SS="${4:-0}"; DUR="${5:-}"
[ -x ./subject_mask ] || swiftc -O subject_mask.swift -o subject_mask
TMP=$(mktemp -d)
mkdir -p "$TMP/f"
ffmpeg -v error -y -ss "$SS" ${DUR:+-t "$DUR"} -i "$IN" -vf "fps=24,scale=${WIDTH}:-2" "$TMP/f/f%04d.png"
./subject_mask "$TMP/f" "$TMP/m"
ffmpeg -v error -y -framerate 24 -i "$TMP/f/f%04d.png" -framerate 24 -i "$TMP/m/f%04d.png" -filter_complex \
  "[0]format=rgb24,split=3[c][r][k];\
[r]format=gray,geq=lum='255*clip((lum(X,Y)-55)/55,0,1)'[ramp];\
[k]format=gray,geq=lum='if(gt(lum(X,Y),6),255,0)'[notbg];\
[1]format=gray,erosion,erosion,erosion,erosion[vm];\
[vm][notbg]blend=all_mode=multiply,gblur=sigma=0.8[core];\
[core][ramp]blend=all_mode=lighten[a];\
[c][a]alphamerge,unpremultiply=inplace=1,format=yuva444p10le" \
  -c:v prores_ks -profile:v 4444 -an "$OUT"
rm -rf "$TMP"
echo "완료: $OUT"
