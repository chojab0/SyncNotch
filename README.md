# 🖤 SyncNotch — 맥북 노치 다이나믹 아일랜드 앱 (Apple Music · 실시간 가사 · 스펙트럼)

준우의 **맥북프로 14(Apple Silicon, macOS 27.3)** 를 위한 Apple 네이티브 노치 앱.
Apple Music을 틀면 맥북 노치가 아이폰 **다이나믹 아일랜드**처럼 펼쳐지고, 앨범 아트·실시간 싱크 가사·6캡슐 스펙트럼이 노치에 자연스럽게 붙는다.

- SwiftUI + AppKit, 외부 패키지 0개, **macOS 14.0+**
- XcodeGen `project.yml` → GitHub Actions(`macos-latest`, Xcode 26.6)에서 **ad-hoc 서명된 `.app`** 빌드
- **일반 앱(Dock + 설정 창)** 으로 동작 (`LSUIElement = false`). 창을 닫아도 노치는 백그라운드에서 계속 돌고, Dock 아이콘을 누르면 설정 창이 다시 열린다. 메뉴 막대 아이콘은 기본 OFF(설정에서 켤 수 있음).

---

## ⚡ 설치 & 첫 실행 (30초)

1. `SyncNotch.zip`을 다운로드 · 더블클릭해서 압축을 푼다 → **`SyncNotch.app`** 이 나온다.
2. `SyncNotch.app`을 **`/Applications` 폴더로 드래그**한다. (로그인 시 자동 실행이 가장 안정적으로 동작한다)
3. 처음 한 번만 Gatekeeper 통과:
   - 앱을 더블클릭했을 때 "확인되지 않은 개발자" 경고가 뜨면 → **시스템 설정 → 개인정보 보호 및 보안 → 보안 → "확인 없이 열기"** → 비밀번호 입력 → 다시 열기.
   - 또는 터미널에서 한 줄:
     ```bash
     xattr -cr /Applications/SyncNotch.app && open /Applications/SyncNotch.app
     ```
4. Apple Music에서 노래를 재생한다. 처음에는 macOS가 **"SyncNotch이(가) Music을 제어하려고 합니다"** 팝업을 띄운다 → **확인**.
5. 노치 왼쪽에 앨범 아트, 오른쪽에 스펙트럼이 뜨고, 노치에 마우스를 올리거나 클릭하면 카드가 펼쳐진다. 바깥을 클릭하면 접힌다.

> 이 앱은 Apple 개발자 인증서가 없는 **ad-hoc 서명** 빌드라, 업데이트할 때마다 Music 제어 권한을 한 번 더 물을 수 있어. **확인**만 눌러 주면 돼.

---

## 🆕 v2.3 하이라이트 (원클릭 업데이트 · Apple Music 원본 가사 · 새 HUD/모션)

1. **인앱 원클릭 업데이트** (`UpdateManager`)
   - 앱을 켤 때 GitHub Releases(`chojab0/SyncNotch`)의 `releases/latest`를 조용히 한 번 확인해요(설정 → 일반에서 끌 수 있음). 새 버전이 있고 `SyncNotch.zip` 에셋이 있으면 **설정 → 일반 → 앱 업데이트**에 배너(태그·릴리스 노트·크기)가 뜨고 사이드바 아래에 민트 점이 생겨요.
   - **지금 업데이트**를 누르면 `~/Library/Caches/SyncNotch/updates/`에 진행률과 함께 내려받고 → `/usr/bin/ditto -xk`로 풀어 `SyncNotch.app`을 확인 → 앱이 종료된 뒤 현재 앱 번들 경로(예: `/Applications/SyncNotch.app`)를 새 번들로 바꾸고 `xattr -cr` 후 `/usr/bin/open`으로 다시 여는 작은 `/bin/sh` 스크립트를 `nohup`으로 띄운 뒤 스스로 종료해요. 실패(네트워크·에셋 없음·쓰기 불가 등)는 숨기지 않고 그대로 알려 줘요.
   - GitHub Actions는 이제 `project.yml`의 `MARKETING_VERSION`을 읽어 **`v<버전>` 릴리스**를 만들고 `SyncNotch.zip`을 에셋으로 첨부해요 — `releases/latest`가 항상 최신 빌드를 가리켜요.
2. **Apple Music 원본 음절별 가사(TTML)** (`AppleMusicLyrics.swift`)
   - 설정 → 음악 & 가사 → **가사 소스**: `LRCLIB / NetEase (기본, 로그인 불필요)` 또는 `Apple Music 원본 (음절별, 1회 로그인)`.
   - `Apple Music 로그인…`을 누르면 `music.apple.com`이 열린 `WKWebView` 창이 뜨고, 로그인 후 페이지가 심는 **세션 토큰(`media-user-token` 쿠키)만** 읽어 `~/.syncnotch/AppleMusic/session`(폴더 700 · 파일 600)에 보관하고 창을 닫아요. **Apple 계정 비밀번호는 읽거나 저장하지 않아요.** `로그아웃 · 토큰 삭제`는 토큰과 웹 로그인 세션(쿠키)을 함께 지워요.
   - 동작 방식은 `adrielakak/GravityNotch`와 같아요: music.apple.com 스크립트의 공개 웹 토큰(`AMPWebPlay` JWT) + 세션 토큰으로 `/v1/catalog/{storefront}/songs/{id}/syllable-lyrics` → `/lyrics`를 요청해 TTML의 `<p begin end>`·`<span begin end>` 음절/단어 타임스탬프를 SyncNotch의 단어 모델에 넣어요. 노치 펼친 카드의 단어 강조와 라이브 가사 바탕화면의 `KaraokeLineText`가 **음절 단위로** 차오르며, 결과는 소스별 캐시(`(apple)`)로 보관돼요.
   - 정직한 안내: Apple Music 구독이 필요하고 Apple Music 웹 플레이어(amp-api)를 비공식으로 이용해요. 로그인 전이거나 토큰이 만료(401/403)되거나 곡이 카탈로그에 없거나 Apple이 방식을 바꾸면 **조용히 LRCLIB → NetEase → iTunes 영문 폴백**으로 넘어가요.
3. **초슬림 대칭 볼륨·밝기 HUD** — 총폭 `notchWidth + 96pt`(날개 48pt씩)로 메뉴 막대 아이콘을 절대 침범하지 않아요. 왼쪽 날개는 음량/밝기에 따라 바뀌는 SF Symbol(`speaker.slash/wave.1/2/3`·`sun.min/max`), 오른쪽 날개는 고정폭(tabular) %, 하드웨어 노치 바로 아래에는 좌우 16pt 여백의 슬림 캡슐 진행 막대가 가로지려요. 빠르게 음량/밝기 키를 연타해도 숨김 타이머가 서로 경쟁하지 않고, 음량 ↔ 밝기 전환은 알약 폭 변화 없이 내용만 부드럽게 바뀌어요.
4. **펼침 전용 모션 블러 (3pt → 0pt)** — 펼쳐질 때만 0.14초 ease-out으로 초점이 맞춰지듯 블러가 걷히고, 접힐 때는 항상 0pt예요.
5. **접힌 날개 먼저 집어넣고 펼치기** — 펼침이 시작되면 작은 앨범 아트·스펙트럼이 0.075초 ease-in으로 먼저 사라진 뒤 알약이 스프링(`expand 0.35/0.72`)으로 자라며 큰 카드를 보여 주고, 잠시 뒤 큰 카드의 아트·스펙트럼이 드러나요.
6. **잠금 해제 후 완전히 닫혔다가 다시 열기** — 해제 체크 플래시(.flash) 뒤 **맨 하드웨어 노치**(`postUnlockClosed`, 약 0.20초)로 날개를 비운 채 완전히 닫혔다가, 살아 있는 라이브 액티비티(음악 아트·스펙트럼)가 다시 스프링으로 열려요.
7. **왼쪽 자물쇠 벡터 애니메이션** — iOS 잠금 화면 리듬을 따라 해제(`.unlocking`) 때 고리가 스프링 오버슈트로 위로 들리고(몸통 살짝 딥 → 리바운드) 0.14초 뒤 오른쪽 다리를 축으로 오른쪽으로 스윙해 열려요. 전부 순백(초록 없음).
8. **라이브 가사 바탕화면 레이아웃·성능** — 활성 줄이 뷰포트 높이의 **40% 초점 앵커**에 오도록 고치고(큰 리스트가 프레임 가운데 정렬돼 위로 밀리던 버그 수정), 긴 한국어 가사는 30–34pt로 **두 줄까지 자연스럽게 줄바꿈**되어 말줄임(…)이 생기지 않아요. 가사가 없는 곡이 확정되면 앨범·제목이 화면 가운데로 스프링(0.55s) 이동해 `♪ 가사가 없는 곡이에요`를 보이고, 불러오는 중에는 이전 가사를 지우지 않아 깜박임이 없어요. 고재생 빈도(`LiveLyricPlayhead`)는 활성 줄 하나만 구독하고, 블러 배경은 곡당 한 번만 렌더해요.
9. **엣지 라이트** — 설정 슬라이더로 두께(4–48pt) · 강도(0.2–1.5x) · 번짐(6–48pt)을 조절해요. 화면 네 변 빛은 **배경화면 레벨(`desktopWindow + 2`)**의 클릭 통과 창이라 모든 앱 창 뒤·배경화면 위에만 살아요. SwiftUI `.blur` 필터 없이 `.drawingGroup()`(Metal)으로 합성해 배경화면 프레임 드랍을 없앴어요.

### ✨ v2.3.3 — 물결 왜곡 · 진짜 빛 엣지 · 끊김 없는 가사
- **진짜 Metal 물결 왜곡** (`WaterRipple.metal` · `WaterRippleShader.swift`): 앨범 테두리의 하드한 선 파문을 지우고, **블러 배경 레이어에만** `layerEffect` 물결 굴절을 적용해요(앨범 표지·제목·가사는 항상 선명). 앨범의 실제 위치·크기·모서리 반경을 따라가는 라운드 사각형 SDF + 가우시안 밴드 `sin` 파동 + 옅은 코스틱 스페큘러(±10%)로, 저음(서브베이스·베이스) 온셋마다 최대 4개 파문이 물방울처럼 퍼져 나가요. 파문이 없거나 일시정지·잠금·설정 OFF면 `TimelineView`가 완전히 멈춰요(비용 0). `default.metallib`이 없으면 조용히 원본 배경만 그려요.
- **엣지 라이트가 선이 아니라 진짜 빛으로** (`EdgeGlowController.swift`): 5겹 하드 스트로크를 지우고 위·아래·왼쪽·오른쪽 **네 개의 지수 곡선 `LinearGradient` 비네트**(1.00 → 0.58 → 0.24 → 0.07 → 0)와 모서리 `RadialGradient` 블렌드로 바꿨어요(하드한 선·X자 이음매 없음, `.blur` 없이 `.drawingGroup()` 60fps). 노치 알약 둘레 랩 글로우는 새 토글 **노치 둘레에도 빛 표시(`edgeGlowShowOnNotch`, 기본 꺼짐)**를 켰을 때만 부드러운 빛으로 그려요 — 기본값에서는 엣지 라이트가 앱 창 위에 전혀 뜨지 않아요.
- **끊김 없는 가사 스크롤 · 진짜 음절 타이밍**: 줄마다 중복 `.id` 제거, 캐스케이드 지연을 보이는 6줄까지만 `min(rel, 6) × 0.032s`(최대 0.19s)로 제한, 뷰포트 밖(`abs(rel) > 10`) 줄은 스프링 애니메이션을 아예 돌리지 않아요. 줄 전환 때 뷰를 갈아 끼우지 않는 안정된 `LyricLineContent` + 항상 붙어 있는 저음 전용 `ActiveLineBreath`(서브베이스·베이스만). Apple Music TTML의 **단어별 종료 시각(`LyricWord.end`)**을 보존해 단어/음절마다 실제 `[begin, end]` 구간으로 `0.35 → 1.0` 불투명도가 차오르고(길게 끄는 음·단어 사이 쉼·2줄 줄바꿈까지 정확), 가사 캐시 버전을 8로 올렸어요.
- **펼친 카드 세로 여백 압축**: `panelHeightBase` 158 → 142(전체 높이 16pt 감소), 아트↔재생바·재생바↔버튼 간격을 조이고 아래 여백 12pt로 정리해 다이나믹 아일랜드 비례로 더 탄탄해졌어요. `MorphingTopRowView`의 펼침 아트·스펙트럼 좌표도 같은 상단 여백 상수를 사용해요.
- **업데이터 안정화** (`UpdateManager.swift`): 확인 타임아웃 30초 · zip 다운로드 120초 · 리소스 600초, 타임아웃·연결 끊김 같은 일시적 오류는 1.5초 간격으로 최대 2번 자동 재시도해요.

---

## 🖥 동작 & 기능

### 1. 다이나믹 아일랜드 노치
- MacBook Pro 14의 실제 노치(`safeAreaInsets.top` + `auxiliaryTopLeftArea/RightArea`)에 맞춰 위는 화면에 flush, 아래 모서리만 둥근 순수 `#000000` 모양. 노치가 없는 외부 모니터에서는 상단 중앙 알약으로 대체된다.
- **접힌 상태**: 왼쪽 22pt 앨범 아트 썸네일 + 오른쪽 작은 6캡슐 스펙트럼. 설정에서 켜면 노치 바로 아래에 **실시간 싱크 가사 한 줄** 알약이 크로스페이드로 표시된다.
- **펼친 상태** (호버 또는 클릭) — 아이폰 다이나믹 아일랜드 Now Playing 레이아웃 그대로:
  - 왼쪽 **56pt 둥근 앨범 아트** (`cornerRadius 12 continuous`)
  - 가운데 **굵은 흰색 곡 제목** + **회색(`#8E8E93`) 아티스트**
  - 오른쪽 **6캡슐 스펙트럼** (가장자리 낮고 가운데 높은 대칭, 3pt 캡슐, 앨범 표지 색 그라데이션)
  - 가운데 줄: `0:19` · **두꺼운 캡슐 진행 막대**(호버/드래그하면 6.5pt → 9pt로 살짝 두꺼워짐, 드래그 탐색 가능) · `-3:44`
  - 아래 줄: `star` · `backward.fill` · `pause.fill/play.fill` · `forward.fill` · `airplayaudio` — 5개가 균등 배치
  - `star` → Apple Music 즐겨찾기(`favorited`, 구버전은 `loved` 폴백) 토글, `airplayaudio` → 사운드 출력 설정 열기
  - 설정에서 가사 한 줄이 켜져 있으면 카드 맨 아래에 조용히 한 줄 더 붙는다.
- **Apple 풍 모션**:
  - 펼침 `.spring(response: 0.40, dampingFraction: 0.80)` — 살짝 탄성 있는 다이나믹 아일랜드 느낌 / 접힘은 크리티컬 댐핑(`damping 1.0`)이라 실제 하드웨어 노치보다 좁아지지 않는다
  - **페이드·블러 전환 없음**: 검은 알약 껍데기의 width·height·bottomRadius만 기하학적으로 모핑하고 내용은 같은 모양 마스크 안에 즉시 표시(+미세한 스케일 0.96)된다
  - 6캡슐 스펙트럼은 가늘게(접힘 1.5pt · 펼침 2pt) 여백 있게
  - 모든 버튼에 `AppleBounceButtonStyle`(누르면 0.84 스케일 + 흰색 14% 원형 하이라이트, 떼면 스프링 바운스)
  - Play↔Pause · Star 토글은 `.contentTransition(.symbolEffect(.replace))`, 이전/다음 곡은 ±3pt 넛지, 별은 누를 때 팝

### 2. Apple Music 실시간 연동 + 진짜 싱크 가사
- `AMDiscordRP`에서 검증된 로직을 그대로 가져왔다:
  - `NSAppleScript`로 1초마다 재생 상태·곡·아티스트·앨범·길이·재생 위치·좋아요를 읽고, `com.apple.Music.playerInfo` 분산 알림이 오면 즉시 갱신
  - MediaRemote 보조 폴백 (AppleScript가 곡을 못 읽을 때만)
  - 20fps 로컬 타임라인 보간 — 가사가 끊기거나 늦게 튀지 않는다
- **가사 검색**: `LRCLIB` (제목·아티스트·길이 ±5초·버전 태그 검증) → `NetEase Cloud Music` → `iTunes 영문 제목 폴백` → 다시 LRCLIB/NetEase. 결과는 `~/.syncnotch/cache/`에 캐시.
- **가짜 단어 타이밍 없음**: 줄 타임스탬프만 있는 LRC는 부드러운 줄 크로스페이드로만 전환한다. **Enhanced LRC(`<mm:ss.xx>`) 단어 타임스탬프가 실제로 있을 때만** 단어별 강조.
- **앨범 아트**: Music.app 현재 곡의 앨범 아트 원본 → 없으면 iTunes Search API의 **600×600** 커버. 메모리 + `~/.syncnotch/artwork/` 디스크 캐시.

### 3. 6캡슐 스펙트럼 + 색상 모드
- **색상 모드** (설정 → 스펙트럼 & 색상):
  - **앨범 표지 색 자동**: 600×600 표지를 28×28로 다운샘플링해 12개 색상(hue) 구간을 채도·밝기 가중으로 집계 — 어둡고 칙칙한 검정·회색은 제외하고 선명한 두 색을 뽑아 위→아래 그라데이션으로 쓴다. 표지가 바뀌면 색도 바로 바뀐다.
  - **직접 지정**: 화이트 · 민트(`#34F5A5`) · 블루 · 인디고 · 핑크 · 오렌지 프리셋 스와치 + 네이티브 `ColorPicker`
- **실시간 시스템 오디오 반응** (기본 OFF, v2.2에서 더 활발하게): 왼쪽부터 40–100 / 100–250 / 250–700 / 700–2200 / 2200–6000 / 6000–14000 Hz 로그 밴드, dB 스케일(**-54…-10 dB** → 0.08…0.93) + 기울기 보정 + **소프트 니**(1-(1-x)^1.7)로 중간값을 부드럽게 끌어올려 잔잔한 인디 곡도 6개 바가 모두 출렁인다 + 비대칭 어택/릴리즈(**0.90/0.36**). 값은 0.93 상한이라 100%에서 평평하게 잘리지 않는다(flat-top 방지). 기본 반응 모드도 왼쪽 저음·가운데 보컬·오른쪽 고음 특성을 살리면서 더 날카롭고 대비가 크게 움직인다.
  - 켜면 **ScreenCaptureKit 오디오 전용 `SCStream`** 으로 시스템 소리를 받아 **Accelerate vDSP FFT(2048)** → 6개 로그 밴드(45Hz~9kHz)로 분석한다. 이때 macOS가 "시스템 오디오 녹음" 권한을 물어본다.
  - 권한이 없거나 실패하면 **Apple Music 재생 상태에 맞춘 부드러운 재생 반응 애니메이션**으로 자동 대체된다: 재생 중일 때만 유기적으로 움직이고, 일시정지하면 조용히 가라앉는다.
  - 정직하게: 이 기능은 *시스템 오디오 캡처* 권한이 필요하고, 켜지 않아도 스펙트럼은 항상 재생 반응으로 살아 있다.

### 4. 잠금 화면 — Glance 양보 or 잠금화면 노치 UI
- 설정 → 잠금화면에서 선택:
  - **숨김 (Glance 양보)**: `com.apple.screenIsLocked`가 오면 노치 창을 완전히 숨겨 Glance와 겹치지 않는다. (화면 잠자기 중에도 숨김)
  - **잠금화면 노치 UI** (기본): 잠금 중 노치에 연출을 띄운다.
    - 왼쪽: `lock.fill` → 해제 시 `lock.open.fill` (SF Symbols replace + bounce)
    - 오른쪽(v2.2 · **iPhone Duo Touch ID 애니메이션**): **Touch ID 사용 가능 기기**면 Apple 공식 `touchid` SF Symbol 지문이 기본 **애주르 블루(#0C7BC8)**로 놓이고, **중심에서 바깥 능선으로 퍼지는 밝은 시안(#2EEDFF) 소나 펄스 링**이 약 **0.95초 주기**로 지문을 훑는다. 등장할 때는 초점이 맞아오듯 블러 → 선명 + 살짝 확대(0.86 → 1.0)로 페이드 인 (YouTube `SDeponkMKzE` “Touch ID and Airplane Mode animations on iPhone Duo.” by ShoesTuber 를 프레임 단위로 확인해 재현). Touch ID가 없으면 **`@ # $ % ^ & ! *` 비밀번호 마스크 글리프**가 한 칸에서 순서대로 페이드 인/아웃
    - 해제(`screenIsUnlocked`) 순간: 지문이 **순수 흰색(.white)**으로 차오르고 → **흰색** `checkmark.circle.fill` 체크 플래시 → 체크가 작아지며 사라지는 **같은 순간** 컴팩트 노치의 앨범 아트·스펙트럼이 같은 스프링(`response 0.32 · damping 0.96`)으로 미끄러져 들어와 **끊김 없는 하나의 모핑**으로 이어진다. 잠금 중에도 **같은 검은 알약·같은 NSWindow가 계속 살아 있고**(새로 만들거나 바꿔 끼우지 않음), 바깥 테두리·글로우 스트로크는 없다
    - 잠금 화면의 모든 색은 흰색만 사용(초록/민트 없음). 해제 모핑이 정착할 여유(0.60초)를 남긴 뒤 창을 정리해 끝에서 잘리거나 튀지 않는다
  - **설정 창 / (선택) 메뉴 막대에 미리보기 버튼 2개**: `잠금화면 Touch ID 미리보기`, `잠금화면 비밀번호 미리보기` — 약 2.5초 잠금 상태 → 해제 애니메이션 → 접힘.
  - **실제 잠금 화면 표시**: `jonnyoo/glance`와 같은 비공개 SkyLight(WindowServer) 방식 — `dlopen`/`dlsym`으로 `SLSMainConnectionID` · `SLSSpaceCreate(conn, 1, 0)` · `SLSSpaceSetAbsoluteLevel(conn, space, 400)` · `SLSShowSpaces` · `SLSSpaceAddWindowsAndRemoveFromSpaces` · `SLSRemoveWindowsFromSpaces`를 불러 알림 센터 잠금 화면 레벨의 전용 space에 노치 창을 붙인다. 실제로 잠긴 동안(`CGSSessionScreenIsLocked`)에만 붙이고 해제 즉시 분리하며, 로드 실패 시 조용히 일반 창으로 폴백한다. 잠금/해제 알림이 누락되면 wake 후 세션 상태로 다시 맞춘다.

### 5. 음량 · 밝기 + 노치 HUD
- **음량**: CoreAudio HAL (`kAudioHardwareServiceDeviceProperty_VirtualMainVolume`, 실패 시 `kAudioDevicePropertyVolumeScalar`/Mute 폴백) — 별도 권한 없음. 음소거 토글 포함.
- **밝기**: `DisplayServices.framework`를 `dlopen`/`dlsym`으로 동적 로드(`DisplayServicesGetBrightness`/`SetBrightness`) — 프레임워크 링크 없음, 내장 Apple Silicon 디스플레이에서 동작, 외부 모니터면 슬라이더가 안내 문구로 바뀐다.
- 설정 창의 **음량 & 밝기** 섹션에 라이브 슬라이더.
- **노치 음량·밝기 HUD** (기본 ON): 별도 팝업 창이 아니라 **노치 알약 자체가 좌우로 넓어지는 슬림 HUD 모드**로 표시된다 — 왼쪽에 스피커/해/음소거 SF Symbol, 오른쪽에 매끄러운 캡슐 막대 + 숫자 %, 1.5초 뒤 원래 노치로 접힌다. 노치가 펼쳐져 있거나 잠금/숨김 상태면 방해하지 않는다.
- **기기 연결 · 충전 노치 알림** (기본 ON): CoreAudio HAL(기본 출력 변경)로 에어팟·블루투스 헤드폰/스피커 연결을 감지해 왼쪽 아이콘+펄스 링, 오른쪽 기기 이름+“연결됨”을 2.6초간 보여 주고, IOKit.ps로 배터리→AC/충전 전환을 감지해 왼쪽 “충전 중”, 오른쪽 배터리 %+미니 충전 링을 2.5초간 보여 준다. 설정의 미리보기 버튼으로 바로 확인 가능.
- 정직하게: macOS 기본 시스템 HUD를 끄거나 가리지 않는다. 미디어 키를 가로채는 데 손쉬운 사용 권한이 필요하고 macOS 정책상 막히는 경우가 있어, 대신 바뀐 값을 감지해 노치 HUD로 보여 준다.

### 6. 키보드 청소 잠금 (`KeyboardCleanTool` 대체)
- 전체 화면 어두운 오버레이 + 큰 `keyboard` 아이콘.
- **권한 없이도 동작**: 오버레이 창이 키 윈도우가 되어 일반 키 입력을 삼킨다(`KeyCaptureNSView`, `performKeyEquivalent` 포함).
- **완전 잠금** (손쉬운 사용 권한이 있을 때 자동 활성): `CGEvent` 탭으로 `Cmd+Tab` 같은 단축키까지 차단.
- **절대 잠기지 않는 안전장치**:
  - 중앙 버튼을 **1.6초 길게 누르기** → 해제 (진행 링)
  - **Esc를 1.5초 길게 누르기** → 해제
  - **`Cmd + Option + Esc`는 항상 통과** (시스템 Force Quit 창이 뜸)
- 설정 창 / (선택) 메뉴 막대에서 시작.

### 6.5. 상태 전환 애니메이션 (v2.2)
- 접힘 ↔ 펼침 ↔ HUD/연결/충전 ↔ 잠금/해제까지 모든 노치 상태 전환이 **하나의 연속 스프링**으로 이어진다: 커질 때 `NotchMotion.expand`(`response 0.35 · damping 0.72`), 줄어들거나 해제 모핑일 때 `NotchMotion.collapse`/`seamless`(`response 0.32 · damping 0.96`).
- NSWindow 크기 변경은 접힘 스프링이 마지막 픽셀까지 정착할 때까지(0.62초 여유) 미뤄 애니메이션 끝이 잘리지 않는다.

### 7. 로그인 시 자동 실행 (Launch at Login)
- 설정 → 일반의 **"로그인 시 자동 실행"** 토글 하나로 동작:
  1. `SMAppService.mainApp.register()` (macOS 13+)를 먼저 시도하고 실제 `status`를 표시한다 (`.enabled` → "시스템 로그인 항목으로 등록됨").
  2. ad-hoc 서명 빌드에서 macOS가 거부하거나 `.requiresApproval`로 끝나면 → 자동으로 **`~/Library/LaunchAgents/com.chojab.syncnotch.plist`** 방식으로 폴백 등록한다 (`launchctl enable/bootstrap`, 앱 위치가 바뀌면 plist 경로 자동 갱신). 실행 중 중복 인스턴스는 PID 가드로 즉시 종료.
- "로그인 항목 설정 열기" 버튼으로 `시스템 설정 → 일반 → 로그인 항목`을 바로 열 수 있다.
- 앱을 `/Applications`에 두는 게 가장 안정적이다.

### 8. 앨범 아트 배경화면 & 라이브 가사 바탕화면 (둘 다 기본 OFF)
- **정적 앨범 아트 앰비언트 배경화면**: 곡이 바뀌면 앨범 표지를 화면에 100% 꽉 차게 aspect-fill하고 `.clampedToExtent()` → `CIGaussianBlur`(화면 너비의 5.5%) → `.cropped(to: fullRect)` → `CIColorControls`(채도 1.35 · 대비 1.08 · 밝기 −0.08) → 어두운 세로 스크림(위 0.30 → 가운데 0.22 → 아래 0.40) + 가장자리 비네트로 렌더링한다. 밝은 표지도 무드 있게 가라앉고 검은 테두리·밀키한 회색 안개가 생기지 않는다. 원래 배경화면 URL은 화면별 디스플레이 UUID로 기억해 두고, 끄거나 앱을 종료하면 그대로 복원한다.
- **라이브 가사 바탕화면**: 배경화면 바로 위·데스크톱 아이콘 바로 아래 레벨(`desktopWindow + 1`, 클릭 통과)의 테두리 없는 전체 화면 창. 왼쪽(~40%) 큰 라운드 앨범 표지 + 곡 제목·아티스트, 오른쪽(~43%) Apple Music 풀스크린 스타일 실시간 싱크 가사. 배경은 같은 앨범 아트를 블러한 앰비언트 이미지. 가사 줄·트랙이 바뀔 때만 다시 그려 CPU를 적게 쓰고, 잠금 중·화면 잠자기 중에는 숨긴다. 정적 배경화면과 따로 켜고 끌 수 있으며 끄면 창만 닫히고 바탕화면 설정은 그대로다.
  - **v2.2 가사 스크롤**: 모든 줄을 한 흐름으로 두고 활성 줄이 세로 중앙 초점 슬롯에 오도록 스프링(`response 0.52 · damping 0.86`)으로 스크롤한다. 활성 줄이 넘어가면 **바로 아래 줄부터 맨 끝 줄까지 `rel × 0.038초`씩 늦게 출발**해 가사 블록이 물결처럼 차례로 따라 올라온다. 활성 줄 흰색 100% · scale 1.0 / 한 줄 아래 38% · 0.96 / 그 아래 16% · 0.94, 위아래 가장자리는 부드럽게 페이드.
  - **노래방 가사 와이프**: Enhanced LRC의 **실제 단어 타임스탬프(`<mm:ss.xx>`)가 있는 활성 줄만** 왼쪽→오른쪽으로 흰색이 부드럽게 차오른다(채워진 부분 white · 남은 부분 white 35%). 단어 타임스탬프가 없는 일반 LRC 활성 줄은 은은한 글로우 강조만 하고 가짜 단어 점프를 만들지 않는다.
- **엣지 라이트 (v2.2 · 기본 OFF)**: 설정 → 배경화면(또는 스펙트럼 & 색상)에서 켜는 오디오 반응 화면 가장자리 글로우. 화면 네 변을 따라 부드럽게 번지는 둥근 사각형 테두리 + 회전하는 앵귤러 그라데이션 스윕, 그리고 상단 중앙에는 **SyncNotch 알약의 실제 폭·높이·모서리 반경을 그대로 감싸는 랩 엣지**가 있어 접힘 ↔ 펼침 ↔ HUD/연결/충전 모핑과 **같은 스프링**으로 함께 움직인다. 밝기와 스윕 속도(14–219°/s)는 `SpectrumEngine`의 서브베이스 + 전체 RMS 에너지에 반응한다. 색은 **앨범 표지 색 자동** 또는 **직접 지정(프리셋 + ColorPicker)**, 클릭 통과 창이라 다른 앱 조작을 막지 않으며 잠금 중·화면 잠자기 중에는 숨긴다.
- **가사 싱크 (v2.2)**: AppleScript 폴링은 질의를 시작한 시각과 끝난 시각의 **중간 시점(`queryStart + rtt/2`)**을 기준점(anchor)으로 삼아 `anchorPosition + 경과 시간`으로 보간한다 — 폴링 왕복 지연만큼 가사가 뒤처지지 않고, `com.apple.Music.playerInfo` 알림이 오면 즉시 다시 앵커를 잡는다. 탐색·일시정지는 즉시 반영. 그래도 곡마다 조금씩 어긋나면 설정 → 음악 & 가사 → **가사 싱크 미세 조정(고급)** 슬라이더(−3.0…+3.0초 · 0.1초 단위 · 0.0초 초기화, 기본 0.0초)로 노치 가사 바·펼친 카드·라이브 가사 바탕화면을 한 번에 맞출 수 있다.
- **가사 오매칭 차단 (v2.2)**: 제목이 진짜로 같은 후보(정규화 완전 일치 · 포함 관계 · 편집 유사도 0.85 이상)만 받는다 — 아티스트와 길이만 맞고 제목이 다른 후보(예: 고백극장(잔나비) ↔ JUNGLE(잔나비))는 절대 받지 않는다. 제목 정확 + 길이 정확(±2초) 후보와 Enhanced LRC(단어 타임스탬프) 후보를 우선해 라이브·리마스터·방송 버전이 섞이지 않는다. 캐시 버전을 올려(6) 이전에 잘못 캐시된 가사도 자동 폐기된다.

### 9. 선택형 메뉴 막대 아이콘 (기본 OFF)
- 설정 → 일반 → **"메뉴 막대 아이콘 표시"** 를 켜면 메뉴 막대에서 노치 표시/가사 한 줄/HUD/잠금 화면 모드/미리보기/키보드 청소/로그인 시 자동 실행을 빠르게 켜고 끌 수 있다.
- 기본은 꺼짐 — SyncNotch는 Dock과 설정 창이 있는 **일반 앱**으로 동작한다. 설정 창을 닫아도 노치는 계속 돈다. `Cmd + ,` 또는 Dock 아이콘 클릭으로 다시 연다.

---

## 🗂 구조

```
sync-notch-mac/
├─ project.yml                      XcodeGen (macOS 14.0+, com.chojab.syncnotch, LSUIElement=false)
├─ Support/Info.plist               Music 자동화 · 시스템 오디오 캡처 안내 문구
├─ Resources/Assets.xcassets/       AppIcon (10종) · AccentColor(#34F5A5)
├─ scripts/make_icon.py             앱 아이콘 생성기 (1024 스쿼클 + 노치 + 스펙트럼)
├─ .github/workflows/build-syncnotch.yml   macOS 빌드 → ad-hoc 서명 → SyncNotch-mac.zip
└─ Sources/SyncNotch/
   ├─ SyncNotchApp.swift · AppDelegate.swift      진입점(단일 인스턴스) · 메뉴 · Combine 배선
   ├─ NotchGeometry.swift · NotchController.swift  노치 치수/프레임 · 패널 창 · 호버/클릭 · 잠금 레벨
   ├─ NotchRootView.swift                          루트 + 접힌 노치(아트/스펙트럼) + 가사 알약
   ├─ NotchExpandedView.swift · NotchStyle.swift   다이나믹 아일랜드 카드 · 모양/버튼/슬라이더/스펙트럼
   ├─ LockScreenManager.swift · LockScreenNotchView.swift  잠금 이벤트 · 지문/비밀번호 연출 · 미리보기
   ├─ NotchSkyLight.swift                         비공개 SkyLight(dlopen) 잠금 화면 space 위임
   ├─ DeviceConnectionMonitor.swift               CoreAudio 기본 출력 변경(에어팟·블루투스) 감지
   ├─ PowerSourceMonitor.swift                    IOKit.ps 배터리→AC/충전 감지
   ├─ LiveLyricsWallpaperController.swift         라이브 가사 바탕화면 창(왼쪽 표지·오른쪽 싱크 가사)
   ├─ PlayerEngine.swift · MusicMonitor.swift · MusicController.swift · MediaRemoteFallback.swift
   ├─ LyricsService.swift · LrcParser.swift(Enhanced LRC) · LyricMatcher.swift · LyricTimeline.swift
   ├─ LyricsCache.swift · ITunesCatalog.swift · ArtworkLoader.swift · AlbumPalette.swift · HTTP.swift
   ├─ SpectrumEngine.swift · SystemAudioSpectrumAnalyzer.swift  재생 반응 + SCStream FFT 6밴드
   ├─ SystemControls.swift                         CoreAudio 볼륨/음소거 + DisplayServices 밝기 + HUD 감지
   ├─ LaunchAtLoginManager.swift                   SMAppService + LaunchAgent 폴백
   ├─ KeyboardCleanController.swift                오버레이 + KeyCapture + CGEvent 탭 + Esc/버튼 길게
   ├─ WallpaperSyncController.swift                앨범 아트 앰비언트 배경화면 + 원본 복원
   ├─ AppleMusicLyrics.swift                        v2.3 Apple Music TTML 음절별 가사 · 1회 로그인 창 · 서버 세션 토큰(0600)
   ├─ UpdateManager.swift                           v2.3 인앱 원클릭 업데이터 (GitHub Releases · ditto · sh 스크립트)
   ├─ EdgeGlowController.swift · SystemAudio…       v2.3.3 엣지 라이트(배경화면 레벨 · 4변 지수 빛 비네트 + 모서리 라디얼 · 노치 랩 글로우 토글)
   ├─ WaterRipple.metal · WaterRippleShader.swift   v2.3.3 라이브 가사 바탕화면 Metal 물결 왜곡(layerEffect · 라운드 사각형 SDF)
   ├─ SettingsStore.swift · SettingsWindowController.swift · SettingsRootView.swift · SettingsSections.swift
   ├─ StatusBarController.swift                    선택형 메뉴 막대 아이콘
   ├─ Constants.swift · Models.swift · Logger.swift
```

## 🔐 권한 정리 (정직하게)

| 권한 | 언제 묻나 | 없으면 |
|---|---|---|
| **자동화 → Music** | 첫 실행 직후 Apple Music 정보를 읽을 때 | 곡 정보·가사가 안 떠요 → 시스템 설정 → 개인정보 보호 및 보안 → 자동화에서 SyncNotch → Music 켜기 |
| **손쉬운 사용(Accessibility)** | 설정 → 일반 → 키보드 청소 "권한 요청"을 누를 때만 | 키보드 청소는 여전히 일반 키 입력 차단으로 동작. `Cmd+Tab` 같은 단축키 차단(완전 잠금)만 빠짐 |
| **화면 · 시스템 오디오 녹음** | 설정 → 스펙트럼 → "실시간 시스템 오디오 반응"을 켤 때만 | 재생 반응 애니메이션 스펙트럼으로 자동 대체 |

그 밖의 기능(음량·밝기·잠금화면 연출·HUD·배경화면·로그인 시 자동 실행)은 추가 권한 없이 동작한다.

## 🔧 문제 해결

- **노치가 안 보여요**: 설정 → 일반 → "노치 표시" 확인. 노치 없는 외부 모니터에선 상단 중앙 알약으로 뜬다.
- **곡 정보가 안 떠요**: 시스템 설정 → 개인정보 보호 및 보안 → 자동화 → SyncNotch → Music 켜짐 확인. macOS 26 일부 환경에서 보관함에 없는 스트리밍 곡은 AppleScript가 정보를 거부할 수 있다(MediaRemote 폴백 시도). 곡을 보관함에 추가하면 안정적.
- **가사를 못 찾아요**: 설정 → 음악 & 가사 → "가사 새로고침". 그래도 없으면 그 곡이 LRCLIB·NetEase에 없는 것.
- **스펙트럼이 잘 안 움직여요**: 실시간 오디오 반응은 꺼져 있으면 재생 중일 때만 움직인다. 일시정지하면 조용히 가라앉는 게 정상.
- **잠금화면에서 안 보여요**: macOS 보안 정책에 따라 실제 잠금 화면에서는 가려질 수 있다. 미리보기 버튼으로 연출을 확인하고, 겹침이 싫으면 "숨김 (Glance 양보)" 선택.
- **자동 실행이 안 돼요**: 앱을 `/Applications`로 옮긴 뒤 토글을 껐다 켜기. 설정 창의 상태 문구 확인.
- **로그**: `~/.syncnotch/logs/app.log`

## 🧪 빌드

- GitHub Actions: `main`에 푸시하면 `Build SyncNotch (macOS ad-hoc app)` 워크플로가 `SyncNotch.app`을 빌드 → `codesign --force --deep --sign -` → `SyncNotch-mac.zip` 아티팩트 업로드 + `project.yml`의 버전으로 **`v<버전>` GitHub Release**(`SyncNotch.zip` 에셋) 생성/갱신.
- 로컬(Mac + Xcode 26.6 + XcodeGen):
  ```bash
  brew install xcodegen
  xcodegen generate --spec project.yml
  xcodebuild -project SyncNotch.xcodeproj -scheme SyncNotch -configuration Release -destination 'generic/platform=macOS' -derivedDataPath build build
  ```
- macOS 27 Command Line Tools의 `libSwiftUIMacros.dylib` 오류를 피하려고 **Xcode(26.6) 빌드**를 사용한다. `@State`는 화면 로컬 상태에만 최소한으로 쓰고, 공유 상태는 전부 `@StateObject`/`@ObservedObject` + `ObservableObject`/@Published 로 관리한다.

## ⚠️ 맥에서 직접 확인해야 하는 것 (Linux 제작 환경에서 검증 못 함)
- 실제 Xcode 26.6 컴파일(CI에서 확인)과 실기기 실행
- MacBook Pro 14 노치 정렬(노치 폭/높이·메뉴 막대 간섭), 펼침/접힘 애니메이션 느낌
- 실제 잠금 화면에서의 표시 여부, Glance와의 겹침
- Apple Music 자동화 권한/곡 정보, 실시간 시스템 오디오 권한 흐름, DisplayServices 밝기, 배경화면 적용·복원
