# 🐾 펫 큐브 (Pet Cube)

떠나보낸 반려동물을 작은 화면과 크리스탈 큐브 속에 다시 불러내는 프로젝트예요.
이름을 부르면 고개를 갸웃하고, "손" 하면 손을 주고, "보고 싶어" 하면 저 멀리서 달려와 맥북 화면으로 뛰쳐나와요.

> **처음이라면 노션 설명서부터 보세요.** 코딩을 몰라도 AI에게 문장을 붙여 넣으며 따라 할 수 있게 썼어요.
> 👉 **[초보자 설명서 (노션)](https://app.notion.com/p/426e9056d6a181079bcad703424fa8b1)**

## 이런 걸 해요

| 말하기 | 반응 |
|---|---|
| (이름) | 서 있으면 갸웃, 앉아 있거나 자고 있으면 일어나서 반겨요 |
| 손 / 앉아 / 엎드려 / 점프 | 그 동작을 해요 |
| 자자 / 잘 자 | 한 바퀴 돌고 누워서 자요 |
| 예쁘다 / 착하다 / 사랑해 | 폴짝폴짝 반겨요 |
| 산책 가자 | 화면 밖으로 걸어 나가 맥 화면을 가로질러 걷고 돌아와요 |
| 보고 싶어 | 멀리서 달려와 맥 화면으로 뛰쳐나와 반가워해요 |
| (가만히 두기) | 40초 뒤 앉고, 2분 뒤 누워서 자요 |

## 필요한 것

| 부품 | 설명 |
|---|---|
| 보드 | Waveshare ESP32-S3-Touch-AMOLED-1.64 (뒷면 `Rev1`로 확인). [모니펫](https://github.com/tech-bgs/monipet) 케이스를 그대로 써도 돼요 |
| 크리스탈 큐브 | 빔스플리터 큐브. 화면(약 2.2 × 3.5cm)을 덮는 한 변 4cm 정도 |
| USB-C 선 | 데이터가 되는 선 |
| 맥 | Apple Silicon, macOS 14 이상 |
| 이미지·영상 AI | 반려동물 캐릭터와 동작 영상을 만들 때 써요 (예: Higgsfield). 약 300크레딧 |

> **윈도우를 쓰나요?** 보드와 큐브 부분(`board/`, 순서 요약 1~4)은 윈도우에서도 돼요. Python 3, ffmpeg, esptool만 있으면 돼요 (포트 이름은 `COM3`처럼 바꿔 쓰세요).
> 이름 부르기(PetVoice)와 맥 화면으로 뛰쳐나오기(PetShow, `make_alpha.sh`)는 맥 내장 음성 인식·Vision을 써서 맥에서만 돼요.
> 윈도우에서는 큐브 속에서 평소 모습(숨쉬기·꼬리 흔들기·고개 갸웃)이 계속 나와요.

## 폴더

```
board/
  firmware/pet_firmware.bin   보드 프로그램 (모니펫 + 쉬는 얼굴을 끝까지 재생하도록 한 줄 수정)
  firmware/*.patch            바꾼 내용 (firmware-taby e7051ac 기준)
  tools/build_pack.py         동작 영상 → 보드 얼굴 묶음(pet_assets.bin) 만들기
  tools/spiffsgen.py          ESP-IDF의 SPIFFS 이미지 도구 (Apache-2.0)
mac/
  PetVoice.swift              이름 부르기·명령어·앉기/자기 흐름 (음성 앱)
  PetShow.swift               맥 화면에 아이를 띄우기 (산책 걷기, 보고 싶어 반기기)
  make_alpha.sh               검은 배경 영상 → 투명 배경 영상
  find_walk_loop.py           걷기 영상에서 매끄럽게 이어지는 한 걸음 찾기
  subject_mask.swift          코·눈이 지워지지 않게 몸 윤곽 찾기 (맥 내장 Vision)
  build_petvoice.sh           PetVoice.app, PetShow 만들기
```

## 순서 요약

1. **보드 백업:** `esptool.py --chip esp32s3 --port /dev/cu.usbmodemXXXX read_flash 0 0x1000000 backup.bin`
2. **캐릭터와 동작 영상 만들기:** 검은 배경, 고정 카메라, 처음과 끝이 같은 자세. 목록은 `board/tools/build_pack.py` 맨 위에 있어요.
3. **보드 얼굴 묶음 만들기**
   ```bash
   git clone https://github.com/TRIIIS-LABS/firmware-taby && git -C firmware-taby checkout e7051ac
   python3 board/tools/build_pack.py --clips clips --base firmware-taby/assets/amoled-1.64 --out pet_assets.bin --cube
   ```
   `--cube`는 큐브용이에요. 큐브는 좌우가 뒤집혀 보여서 미리 뒤집어요.
4. **보드에 넣기**
   ```bash
   esptool.py --chip esp32s3 --port /dev/cu.usbmodemXXXX --baud 921600 write_flash 0x40000 board/firmware/pet_firmware.bin 0x440000 pet_assets.bin
   ```
5. **맥 화면 영상 만들기**
   ```bash
   python3 mac/find_walk_loop.py clips/walk_in_place.mp4      # 매끄러운 한 걸음 찾기
   mac/make_alpha.sh clips/walk_in_place.mp4 walk_cycle.mov 600 <시작초> <길이초>
   # walk_cycle.mov 를 10번 이어 붙여 mac/walk_alpha.mov 로 (짧으면 반복할 때 미끄러져 보여요)
   mac/make_alpha.sh clips/greet_front.mp4 mac/greet_alpha.mov 960
   ```
6. **음성 앱 설치:** `mac/petvoice.json`의 `names`에 이름을 넣고 → `mac/build_petvoice.sh`
   - **응용 프로그램 폴더에 PetVoice가 설치되고 켜져요.** Dock에는 안 나오고, **화면 맨 위 메뉴 막대에 🐾 아이콘**이 생겨요.
   - 🐾 메뉴: 지금 상태(듣는 중 · 보드 연결), 마지막에 들은 말, 듣기 잠시 멈추기, 시험해 보기(손·산책 가자·보고 싶어…), 로그인할 때 켜기, 기록 보기, 끄기.
   - 껐다가 다시 켤 때: Spotlight(⌘ 스페이스)에서 `PetVoice`를 찾아 열어요.
   - 처음 한 번만 마이크·음성 인식 허락 창이 떠요. '허용'을 눌러 주세요. 이 맥 전용 서명으로 만들어서, 이름을 바꿔 다시 만들어도 또 묻지 않아요.
   - 기록: `~/Library/Logs/PetVoice.log`
   - 모니펫 앱과 동시에 켜지 마세요 (보드 연결을 서로 차지해요).

## 보드 신호

PetVoice가 USB 시리얼(115200)로 보내는 한 줄 신호예요. `동작>다음동작` = 동작을 한 번 하고 다음으로 넘어가요.

| 신호 | 뜻 |
|---|---|
| `S` | 서 있기 |
| `thumbs_up>idle_01_loop` | 손 주고 서 있기 |
| `perfect_day_01>relaxing_01_loop` | 앉아서 앉아 있기 |
| `perfect_day_02>idle_01_loop` | 일어서기 |
| `relaxing_couch_in>sleeping_loop` | 누워서 자기 |
| `calendar_in>idle_01_loop` | 자다 깨서 일어서기 |
| `break_start>square` / `startup>idle_01_loop` | 걸어 나가기(빈 화면) / 걸어 들어오기 |
| `day_planned>square` | 달려와 뛰어들기(빈 화면) |

## 알아 두면 좋은 것

- **장면이 끝없이 반복되면:** 한 번 재생 자리의 GIF에 무한 반복 표시가 들어간 거예요. `build_pack.py`는 자동으로 `-loop -1`로 만들어요.
- **장면이 바뀔 때 두 마리로 겹쳐 보이면:** 영상끼리 길게 섞은 거예요. `build_pack.py`는 기본 자세와 가장 닮은 순간에서 잘라 이어요.
- **묶음이 안 들어가면 (SpiffsFullError):** 약 10.5MB가 한계예요. 영상을 짧게 하거나 `FPS`·`COLORS`를 낮추세요.
- **되돌리기:** `esptool.py ... write_flash 0 backup.bin`

## 출처와 사용 조건

- 이 저장소의 코드와 설명은 MIT 라이선스예요 ([LICENSE](LICENSE)).
- 보드 프로그램은 [TRIIIS-LABS/firmware-taby](https://github.com/TRIIIS-LABS/firmware-taby) (Apache-2.0)를 모니펫에서 고친 것에 한 줄을 더 고쳤어요. 사용 조건과 출처는 `board/firmware/`의 `LICENSE-firmware`, `NOTICE`, `licenses/`에 있어요.
- `board/tools/spiffsgen.py`는 Espressif ESP-IDF (Apache-2.0)예요.
- Taby나 TRIIIS LABS의 공식 제품이 아니에요.

*방구석 테크랩 · 떠나보낸 희동이를 다시 만나고 싶어서 만들었어요.*
