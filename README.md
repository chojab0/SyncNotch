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

## 💎 v2.6.3 — Apple HomeView 얼굴 등록 · iPhone Duo 듀얼 바이오메트릭 · 얼굴/지문 해제 오판 수정 · 카드 드래그 피드백 루프 수정

1. **노치 확장 → 축소 ease-in-out 커브** (`NotchStyle.swift` · `NotchRootView.swift` — "인 아웃 그거 해야지")
   - `NotchMotion.collapse`를 스프링 대신 가속 후 부드럽게 감속하는 `timingCurve(0.42, 0.0, 0.22, 1.0, duration: 0.34)`로 바꿨다. 접힐 때 펼친 카드 내용은 먼저 `easeOut 0.15초`로 사라지고(`collapseContentFade`), 정착 대기 `collapseSettleDelay`는 0.26 → 0.30초로 맞췄다.
2. **Apple Face ID 글리프 모션** (`FaceIDLockView.swift`)
   - 균일한 둥근 획의 네 모서리 브래킷 + 최소한의 얼굴(세로 눈 2개 · ㄱ자 코 · 살짝 웃는 입꼬리). 스캔 중에는 얼굴만 좌우로 ±3° 끄덕이며 ±2pt 미끄러진다(1.5초 주기).
   - 성공(`unlockMethod == .faceID`)이면 얼굴이 0.7로 줄어 사라지고 브래킷이 원형 링으로 모여들며(`trim 0→1`), 체크가 스스로 그려진다(`trim 0→1` · 0.42초 easeInOut). 실패는 애플 레드(`#FF453A`) + 감쇠 가로 흔들림.
3. **Apple HomeView 페이스 등록 절차 UI** (`LabsSettingsSection.swift` · `FaceIDManager.swift` — "얼굴 등록은 apple homeview 페이스 등록 절차 애니메이션으로 해줘")
   - 거울 모드 **원형** 웹캠 미리보기 둘레의 **4개 아크(위 · 오른쪽 · 아래 · 왼쪽)** 링. 정면 중심 샘플 → 왼쪽 → 오른쪽 → 위 → 아래 순서로 고개를 움직이면 Vision `yaw`/`pitch`가 방향을 감지해 해당 아크가 흰색 → **애플 그린(`#30D158`)**으로 스프링처럼 채워지고 `StrongHapticEngine` 짧은 `틱` 햅틱이 울린다. 지금 안내 중인 방향 아크는 흰색으로 호흡한다.
   - 네 아크가 모두 초록이 되면 빈틈이 닫혀 **완전한 초록 원**으로 합쳐지고 체크가 `.trim(0→1)`로 그려진다(등록 직후 1.7초 완료 연출).
   - **절대 멈추지 않는 대체 저장**: 방향이 6초 안에 안 잡히면 현재 얼굴을 그 방향 템플릿으로 자동 저장(카메라에 `yaw`/`pitch` 자체가 없으면 1.6초), 안내 문구도 "얼굴이 보이지 않아요" · "조금 더 크게 움직여 주세요" 등으로 실시간 교체된다.
   - Vision 방향 부호 수정: 비거울 `.up` 프레임에서 `yaw` + = 사용자의 왼쪽, `pitch` + = 고개를 숙임(아래).
4. **얼굴 인식 중 지문·비밀번호로 풀면 Face ID 성공으로 뜨던 오판 수정** (`LockScreenManager.swift` · `FaceIDManager.swift` — "얼굴 인식 중에 지문인식하면 얼굴 인식 성공한다고 뜨는데")
   - `LockScreenManager.UnlockMethod`(`.faceID` / `.touchID` / `.password`)를 도입해 해제 순간 실제로 그 해제를 일으킨 방법을 확정한다. 얼굴 일치 → 저장된 비밀번호 주입 직전에 `noteFaceIDUnlockTriggered()`를 기록하고, 4초 창 안의 해제만 `.faceID`로 인정한다.
   - 지문·비밀번호로 풀리면 `externalUnlockHandler`가 즉시 웹캠 얼굴 스캔을 취소하고, 완료 연출은 `lastUnlockMethod`만 따른다 — 지문으로 풀면 지문이 순백으로 차오른 뒤 흰 체크, Face ID로 풀었을 때만 링·체크 드로우.
   - 오른쪽 날개 우선순위(`LockRightWingView`): ① 지문 불일치 레드 흔들림 → ② 비밀번호 입력/비밀번호 미리보기 → ③ 해제 중 실제 `unlockMethod` → ④ 잠금 중 듀얼/Face ID/Touch ID. 어떤 경우에도 Face ID가 지문·비밀번호 연출을 가로채지 않는다.
5. **iPhone Duo식 듀얼 바이오메트릭** (`FaceIDLockView.swift` · `LockScreenNotchView.swift` — "얼굴인식과 지문인식 둘다 가능하면 아이폰듀오의 얼굴지문 애니메이션으로 해줘")
   - 실험실 Face ID(켜짐 + 등록됨)와 Touch ID를 **둘 다** 쓸 수 있는 Mac에서는 오른쪽 날개에 `DualBiometricLockView`: Face ID의 둥근 네 모서리 브래킷(스캔 중 밝기 호흡) 안에 Touch ID 지문(애주르 블루 + 시안 소나 펄스 0.95초)을 함께 그린다.
   - 해제 순간에는 실제로 풀린 방법 쪽으로 정리된다 — `.faceID` → 링·체크 드로우, `.touchID` → 지문 순백 완료 → 흰 체크, `.password` → 흰 체크.
6. **잠금 화면 미리보기 모드 명시** (`SettingsSections.swift` · `SettingsRootView.swift` · `AppDelegate.swift` — "왜 지문 비번 미리보기에 페이스아이디")
   - `LockScreenManager.PreviewKind`(`.touchID` · `.password` · `.faceID` · `.dual`)를 추가하고 해제 시퀀스 내내 유지한다. Touch ID·비밀번호 미리보기는 이제 실험실 Face ID가 켜져 있어도 절대 가로채이지 않는다. 실험실 탭에 **Face ID 미리보기 · 듀얼 바이오메트릭 미리보기** 버튼을 추가했다.
7. **잠금 카드 드래그 피드백 루프 수정** (`SettingsSections.swift` `LockCardCustomPositionEditor` — "그리고 이건 뭐야 / 엉망급")
   - 움직이는 카드의 `.local` 좌표로 `translation`을 읽던 탓에 카드가 포인터와 따로 놀며 튀던 문제를 고쳤다. 고정된 16:10 미리보기 캔버스에 `.coordinateSpace(.named("lockCardPreviewCanvas"))`를 두고 `DragGesture(minimumDistance: 0, coordinateSpace: .named(...))`로 읽는다.
   - 드래그 시작 시 `grabOffset = startLocation - 카드중심`을 한 번만 저장하고 매 프레임 `location - grabOffset`을 카드 중심으로 사용(애니메이션 없이 1:1 추적). 카드 반 폭·반 높이 + 5pt 여유로 캔버스 안에 단단히 클램프하며 자석 중앙 스냅(`±0.025` → `0.5`, 안내선 + 햅틱 한 번)은 그대로 유지한다.
8. **Apple Music 움직이는 앨범 표지 (`editorialVideo`, 음소거 HLS `.m3u8` 루프)** (`AnimatedArtwork.swift` · `AppleMusicLyrics.swift` · `LockScreenNowPlayingView.swift` · `LockScreenNowPlayingController.swift` · `NotchMorphViews.swift` · `SettingsStore.swift`)
   - `AppleMusicLyricsService`의 웹 토큰·세션 토큰 요청을 그대로 빌려 `/v1/catalog/{storefront}/search?types=albums&extend=editorialVideo` → `/v1/catalog/{storefront}/albums/{id}?extend=editorialVideo`로 앨범을 찾고, `attributes.editorialVideo.motionDetailSquare.video`(없으면 `motionDetailRaw` → `motionDetailTall` → `motionSquareVideo1x1`)의 `.m3u8` URL을 고른다.
   - 결과는 **메모리 캐시**(긍정 + 네거티브, 키 `album|artist|storefront`, 최대 96개)로 기억해 지원하지 않는 앨범을 반복 조회하지 않는다. 로그인 전·일시 오류는 캐시하지 않고 정적 표지를 그대로 둔다.
   - `AVPlayerLayer` 기반 `AnimatedArtworkLayerView`가 음소거·반복 재생하며, `.readyToPlay`가 된 뒤에만 0.55초 페이드 인한다(실패하면 아무것도 덮지 않음). 재생 중이 아니거나 창이 가려지면(가림·숨김·다른 스페이스) 즉시 `pause()` — 유휴 CPU/GPU 0에 가깝게.
   - **잠금 카드** · **전체 앨범 배경의 큰 표지** · **펼친 노치** 세 곳에 적용. 설정 → 음악 & 가사에 **`움직이는 앨범 표지 (지원 앨범만)`** 토글 추가(기본 켜짐, 끄면 조회·재생 모두 중단).
9. **데스크톱(스페이스) 전환 시 SyncNotch가 따라오던 문제 수정** (`NotchController.swift` `reassertSpacePinnedBehavior` — "자꾸 데스크톱 화면 변경하면 자꾸 syncnotch로 넘어와져")
   - `NSWorkspace.activeSpaceDidChangeNotification`마다 0ms·90ms 두 번 불리던 `reassertSpacePinnedBehavior()` 안의 `panel.orderFrontRegardless()`를 삭제했다. 스페이스를 바꿀 때마다 창을 앞으로 끌어오면서 WindowServer가 SyncNotch 스페이스로 따라오던 원인이었다.
   - 이제 `collectionBehavior`가 다를 때만 고치고, `windowMode == .normal`에서 `panel.frame != fixedPanelFrame`인 경우에만 조용히 제자리로 옮긴다 — 창 순서·포커스는 건드리지 않는다.

## 🧲 v2.6.2 — 풀배경 컨트롤 5칸 대칭 정렬 · 잠금/해제 뒤 실시간 스펙트럼 자동 복구 · Face ID 등록 미리보기 거울 모드

1. **잠금화면 전체 앨범 컨트롤 바를 대칭 5칸으로 정렬** (`LockScreenNowPlayingView.swift` — "이거 아이콘들 왜 이래 정렬이 안되어있어")
   - `★ · ◀◀ · ❚❚/▶ · ▶▶ · AirPlay` — 잠금 카드와 같은 공용 `LockCardAirPlayButton`을 써서 1:1로 맞췄다. 양끝·양옆 슬롯이 모두 44pt, 가운데 재생 버튼 54pt라 재생 버튼 중심이 컨트롤 바의 정확히 50%에 온다. 다섯 아이콘 모두 높이 46pt 프레임에서 세로 가운데 정렬.
   - 진행 줄의 경과·남은 시간 라벨 폭을 똑같이 34pt로 맞춰 진행 트랙도 좌우 대칭. 폭이 좁은 화면에서는 대칭을 유지한 채 슬롯을 균등하게 줄인다.
2. **잠금/해제·잠자기 뒤 실시간 스펙트럼 자동 복구** (`SpectrumEngine.swift` · `SystemAudioSpectrumAnalyzer.swift` — "자꾸 잠금하고풀면 스펙트럼 안된다고 기존으로 자꾸 돌아가")
   - 화면 잠금·잠자기 시작 시 SCStream을 깨끗이 멈추고 오류·권한 경고를 띄우지 않는다. `com.apple.screenIsUnlocked` · `didWakeNotification` · `screensDidWakeNotification` 뒤 약 0.8초 안정화 후 실시간 캡처를 다시 잡는다.
   - 잠금 전환 중 `SCShareableContent`가 디스플레이를 못 찾거나 `SCStream`이 스스로 멈춰도 권한 문제로 단정하지 않고 **0.8s → 2.0s → 4.0s 백오프**로 재시도하며, 복구되면 상태 메시지와 `lastError`를 실시간 모드로 되돌린다. 자동 재시도는 `CGPreflightScreenCaptureAccess()`로 권한을 먼저 확인해 TCC 팝업을 다시 띄우지 않는다.
3. **Face ID 등록 화면 카메라 미리보기 거울 모드** (`LabsSettingsSection.swift` — "페이스아이디 이거 등록 할때 왜 좌우반전 됐어?")
   - `AVCaptureVideoPreviewLayer`의 연결에 `automaticallyAdjustsVideoMirroring = false` · `isVideoMirrored = true`를 설정해 셀프카메라처럼 좌우가 자연스럽게 비치게 했다. 인식·등록에 쓰는 원본 픽셀은 그대로 둔다.

## 🧲 v2.6.1 — 풀배경 잠금화면(왼쪽 큰 앨범 + 오른쪽 싱크 가사) + 카드 드래그·자석 중앙 스냅 + 프레임 드랍 수정 + HUD 초고속 스프링

1. **잠금화면 풀배경 — Apple Music 풀스크린 잠금 레이아웃** (`LockScreenNowPlayingView.swift` · `LockScreenNowPlayingController.swift` — "잠금화면에서 풀배경화면 하면 노치도 사라지고 ... 앨범이 왼쪽으로 가고 가사도 오른쪽에 있으면 좋겠는데")
   - 흐릿한 앨범 앰비언트 배경 위에 데드센터 앨범 한 장 대신 **두 열 레이아웃**: 왼쪽은 큰 둥근 앨범 표지(최대 420pt · 1512×982에서 약 408pt · 부드러운 그림자 · **표지를 누르면 바로 접힘**) + 곡명/가수 + 컴팩트 Liquid Glass 컨트롤 바(진행 막대 드래그 탐색 · ◀◀ ❚❚ ▶▶ · ★).
   - 오른쪽은 **크고 읽기 쉬운 실시간 싱크 가사** — 활성 줄은 순수한 흰색 + 살짝 큰 스케일, 주변 줄은 부드러운 반투명 흰색으로 스프링 스크롤, 단어 타임스탬프가 있으면 노래방처럼 음절별로 차오른다. 가사가 없으면 가운데에 `♪ 가사가 없는 곡이에요`.
   - **노치 알약은 배경 위에 그대로** (`NotchPanel.order(.above, relativeTo: backdrop)`), 배경 아무 곳이나 클릭 또는 Esc로 즉시 암호 화면 복귀. 배경은 비키 창(nonactivating)이라 Touch ID·비밀번호 입력을 막지 않는다. 풀배경 중에는 하단 카드 창을 내리고 접으면 다시 올린다.
   - `FullArtLockModel`·`FullArtProgressModel`로 분리해 20fps 재생 위치는 진행 막대만, 카라오케 헤드는 활성 가사 줄만 구독한다(화면 전체 재렌더 없음).
2. **설정 → 잠금화면: 미리보기 카드 직접 드래그 + 자석 중앙 스냅** (`SettingsSections.swift` · `SettingsStore.swift` · `Constants.swift` · `LockCardLayout.customWindowFrame` — "그냥 예시 화면에서 직접 움직일수 잇게" · "중앙에 놓으면 자동으로 딱 중앙에 놓아주는 그 선")
   - 16:10 미니 잠금화면 캔버스(미니 월페이퍼 · 노치 · `12:50` 시계 실루엣 · 암호 힌트) 위의 리퀴드 글래스 카드를 좌우·위아래 어디로든(시계 바로 아래까지) 드래그.
   - 새 설정 `lockCardPosX`(0.08…0.92 · 기본 0.5) · `lockCardPosY`(0.12…0.88 · 기본 0.76 · 위 0 → 아래 1) · `useCustomLockCardPosition`(한 번 드래그하면 자동으로 켜짐). 실제 잠금 카드 창도 `LockCardLayout.customWindowFrame`으로 **그 좌표 그대로** 렌더(화면 밖으로 잘리지 않게 안전 클램프). 기존 "카드 위치" 피커·아래 여유 슬라이더는 호환 유지.
   - **자석 스냅**: 가로 `x = 0.5` 또는 세로 `y = 0.5`에서 ±0.025 안으로 들어오면 딱 `0.5`로 붙고, 1pt 청록/부루(`#0A84FF`) 글로우 안내선이 그려지며 `StrongHapticEngine.shared.thump(kind: .scrubTick)` 햅틱이 **새로 들어온 순간 한 번** 울린다. 우측 하단에 **`위치 초기화`** 버튼.
3. **맥 전체 프레임 드랍 수정** ("그리고 이거 너무 렉 걸린데 / 맥 전체가 느려지는 듯 프레임 드랍")
   - `EdgeGlowController.swift`: 전체 화면 `EdgeGlowView`의 `.drawingGroup(opaque: false, colorMode: .linear)`(매 프레임 16비트 하프플로트 전체 화면 텍스처)를 **제거**해 CoreAnimation이 그라데이션을 직접 합성(오프스크린 텍스처 0장). 노치 둘레 랩 글로우는 `.nonLinear`(8비트 sRGB)로 교체. `consume()`은 창이 `orderOut`된 뒤 어떤 값도 발행하지 않도록 가드 강화 — 재생 중이 아니면 패널은 항상 내려가 있다.
   - `LiveLyricsWallpaperController.swift`: `WaterRipple` `layerEffect`를 **0.5× 논리 크기 레이어**에 먼저 적용하고 GPU 바이쿨리어로 2× 업스케일(프래그먼트 셰이더 4× 절감 · `WaterRipple.metal`에 `scale` 인자 추가로 파장·속도·변위 1:1 동일) + 물결 `TimelineView`를 **30fps**(1/60 → 1/30). `FluidMeshBackground` Canvas를 **0.35×** 내부 해상도로, `TimelineView`를 **24fps**(1/30 → 1/24)로 낮춰 WindowServer가 120Hz를 지키게 했다.
4. **HUD 반응 속도·부드러움** (`NotchRootView.swift` · `NotchStyle.swift` · `NotchController.swift` · `SystemControls.swift` · `AppDelegate.swift` — "상태바가 좀 느리게 작동하고 부드럽게 움직이지가 않음")
   - 진행 막대 채움을 느린 easeOut 0.12 대신 **`.spring(response: 0.14, dampingFraction: 0.90)`** 스프링으로 `toast.level`(0…1)을 직접 따라가게 변경(기본·인라인 모두). `hudContentSwap`도 같은 스프링으로.
   - 음량/밝기 폴링 0.35초 → **0.05초(20Hz)**(HUD를 못 띄울 땐 7틱마다만 읽음), `SystemControls.$hudToast` → 노치 전달에서 `receive(on:)`·`Task` 홉 제거. HUD가 이미 떠 있으면 `showHUD`가 대기열 없이 같은 런루프에서 `aux`를 즉시 교체한다.
5. **HUD 알림 충돌 방지** (`NotchController.swift` · `SystemControls.swift` — "에어팟이랑 소리랑 겹치는 … 밝기랑 충전이랑 겹치는 버그")
   - 기기 연결(.device)·충전(.charging) 알림이 뜨면 `lastPriorityNoticeAt`을 기록하고, 그 뒤 **2.5초 동안은 자동 음량/밝기 HUD를 띄우지 않는다**. 떠 있는 기기 연결·충전 알림은 자동 HUD가 절대 덮지 않는다(`showHUD`·`presentAux` 이중 가드).
   - CoreAudio 기본 출력 기기 ID가 바뀌면(에어팟 연결 등) 볼륨·음소거 차이를 HUD로 띄우지 않고 `lastVolume`·`lastMute`만 조용히 재기준화.
   - 주변광 자동 밝기의 미세한 드리프트는 무시 — 한 틱(50ms)에 2.5% 이상 진짜 계단 변화이거나 최근 1.5초 안에 키/미디어 키(밝기 키)를 눌렀을 때만 밝기 HUD 표시.

## 🧪 v2.6.0 — 실험실 Face ID (Beta) + 잠금 날개 입장 안무 + 타이머·햅틱·모션 개편

1. **설정 → 실험실 (Labs) 탭 — Glance풍 실험실 Face ID (Beta)** (`LabsSettingsSection.swift` · `FaceIDManager.swift` · `FaceIDKeychainStore.swift` · `FaceIDLockView.swift` — 기본 OFF · 보안 우선)
   - **100% 온디바이스**: `AVFoundation` 카메라 프레임을 RAM에서만 `Vision`(`VNGenerateImageFeaturePrintRequest` · `VNDetectFaceLandmarksRequest` · `VNDetectRectanglesRequest`)으로 분석하고 즉시 버린다. 이미지 저장·전송 0.
   - **AES-GCM 암호화 금고**: 256비트 열쇠를 macOS 키체인에 `kSecAccessControlBiometryAny`(Touch ID) 우선으로 저장(거부되면 키체인 + 앱 수준 Touch ID 게이트로 대체). 얼굴 특징점과 macOS 로그인 비밀번호는 이 열쇠로 AES-GCM 암호화해 `~/.syncnotch/FaceID/`(0600)에만 저장.
   - **두 겹 생존 확인** (엄격도 `보통`/`강함`): 거부 단서 = 화면·사진 사각 테두리, 평면 반짝임. `강함`은 + 자연스러운 깜빡임(눈 EAR) 또는 고개·코 이동 시차 중 최소 1개.
   - **권위 있는 잠금 게이트**: `CGSSessionScreenIsLocked == true`일 때만 `CGEvent`로 비밀번호 주입 · 잠금 사이클당 1회 · 일치/실패/시간 초과(20초) 즉시 카메라 끔.
   - **잠금 화면 오른쪽 날개**: `faceid` 회전 스캔 링 → 흰색 `checkmark` 모프(일치) / `#FF453A` 레드 + 감쇠 흔들림(불일치·스푸핑). 왼쪽은 Apple `lock.fill → lock.open.fill` 그대로.
   - **얼굴 등록 시트**: 라이브 카메라 미리보기 + 진행 링, 정면/좌/우/위/아래 5방향 자동 촬영(+수동 `지금 촬영`), 로그인 비밀번호 입력. **`모든 얼굴·비밀번호 데이터 삭제`** 버튼으로 키체인 열쇠·암호문 파일·캐시를 즉시 삭제. `NSCameraUsageDescription` 추가.
2. **잠금 날개 입장 안무** (`LockScreenNotchView.swift` — "처음에 터치 아이디랑 잠금 아이콘이 나올때 노치랑 따라나와야하는데 그냥 뚝 그자리에서 나외")
   - 잠금 화면이 처음 열릴 때 왼쪽 자물쇠와 오른쪽 Touch ID/Face ID/비밀번호 글리프가 안쪽(`offset ±18pt · scale 0.62 · opacity 0`)에서 시작해, 알약이 열리는 `NotchMotion.expand` 스프링과 정확히 같은 박자로 `CompactNotchShape` 안을 미끄러져 나온다.
3. **짧고 또렷한 2~4ms 클릭 햅틱** (`StrongHapticEngine.swift` · `SettingsStore.swift` · `Constants.swift` — "이거 햅틱 너무 센데 / 소리가 좀 이상한거 같지")
   - 12~18ms 사인파 묶음(‘드르륵’)을 2~4ms 단발 임펄스로 교체(호버 3ms · 틱 2ms · 포스 클릭 4ms). 기본 세기 1.0 → **0.45**, 슬라이더·저장 범위 **0.15…0.85**(예전 기본값 1.0은 자동 이전). 폴백은 `NSHapticFeedbackManager.alignment`.
4. **타이머 눈금자 드래그 가드** (`NotchController.swift` · `TimerNotchView.swift` · `NotchExpandedView.swift` — "타이머 조절하다가 마우스가 딴데로 이동하면 노치가 꺼짐")
   - 마우스 버튼을 누르고 있거나 눈금자 드래그 플래그(`setDragGuard`)가 켜진 동안에는 알약 밖으로 나가도 접지 않는다. 놓으면 평소 0.32초 지연대로 닫힌다.
5. **아이폰 다이나믹 아일랜드 타이머** (`TimerNotchView.swift` — 참고 사진 `IMG_4856.jpg`)
   - 왼쪽: 어두운 반투명 `#FF9F0A` 트랙 원 + 선명한 `#FF9F0A` 남은 시간 호 + 중심에서 호 끝을 가리키는 짧은 주황 시계바늘 틱. 오른쪽: 굵은 tabular `#FF9F0A` 시간, 한 자리 분에도 앞 0 없음(`0:48` · `4:12` · `12:05`).
6. **알람 울림 테두리·헤일로 제거** (`NotchRootView.swift` — "끝나면 나오는 테두리 주황색 이거 없애줘")
   - `TimerRingHalo` 앰버 헤일로와 `shape.stroke(Color.timerOrange…)` 키라인을 제거해, 울림 중에는 순수한 검은 다이나믹 아일랜드 알약 안에 흔들리는 종·카운트다운·원형 아이콘 버튼만 남는다.
7. **펼침 ↔ 접힘 2단계 연속 안무** (`NotchController.swift` · `NotchRootView.swift` · `NotchStyle.swift` — "노치가 안쪽으로 사라짐 >> 펼쳐짐 / 노치가 없어짐 >> 노치가 표시됨")
   - 펼치기: 컴팩트 날개 내용이 가운데로 오므라들며 사라짐(`NotchMotion.wingTuck` 0.11s) → 펼친 카드가 `NotchMotion.expand`(블러 7.5→0pt)로 피어남.
   - 접기: 펼친 카드가 내용을 마스크 안에 남긴 채 `notchWidth`까지 닫힘(`NotchMotion.collapse`) → 0.26초 뒤 컴팩트 날개 내용이 `NotchMotion.wingReveal` 스프링으로 바깥으로 미끄러져 나옴(이중 고스팅·뚝 끊김 없음).
8. **라이브 가사 바탕화면 렉·순간이동 수정** (`LiveLyricsWallpaperController.swift` — "가끔씩 배경인가 그거 좀 순간이동 되는 게 보이고 노래 틀고 배경 나오니깐 렉 걸려")
   - GPU 절감: `FluidMeshBackground`를 **0.5× 내부 해상도** Canvas로 그려 GPU 바이쿨리어 업스케일(`renderScale = 0.5`)하고 `TimelineView`를 **30fps**(`1/30`)로 제한(정적 표지 호흡도 30fps). 파문이 하나도 없으면(`ripples.isEmpty`) `layerEffect`와 TimelineView를 **통째로 건너뛰어** 평소 재생 중 Metal 셰이더 비용 0%.
   - 순간이동 제거: `FluidMeshClock`이 위상을 `2π`로 되감지 않고(비정수 방울 속도 때문에 약 12.6초마다 점프하던 원인) 앞으로만 누적하며, 일시정지·가리짐 복귀 시 `min(dt, 0.05)`로 이어 감. `meshColors` 교체는 `setMeshColors`로 **0.9초 easeInOut 크로스페이드**(하드 스냅 없음).
   - 추가 다듬기: **모든 `.plusLighter` · `.screen` 가산 블렌드를 제거**하고 전부 부드러운 `.normal`로 바꿔 네온 핫스팟·눈부심을 없앴다. 같은 곡의 팔레트는 다시 계산·덮어쓰지 않고(폴백으로 되돌리지도 않는다), 곡이 실제로 바뀐 뒤 처음 오는 진짜 팔레트만 0.9초 크로스페이드한다.
9. **깨끗한 단일 샘플 물결 왜곡** (`WaterRipple.metal` — "그리고 왜곡을 이렇게 하라는게 아닌데 / beatpaper에서 나오는 왜곡")
   - v2.5.5의 R/G/B 프리즘 크로마틱 분산(3회 샘플 · 무지개 색테두리)을 **완전히 제거**하고, beatpaper풍의 깨끗한 **단일 샘플 방사형 사인파 물결**로 교체: `local = SDF − radius`, `env = exp(−local²/2σ²)`, `wave = sin(freq·local)·env·fade·exp(−decay·age)`, `layer.sample(clamp(pos + dir·wave·maxDisp·strength))`. 스페큘러는 **양의 파동 마루에만 `+0.12 · crest`**(어두운 그림자 링·음수 감쇠 0). 최대 변위 26pt(기본 1.2).
10. **macOS Space(데스크톱) 전환 시 노치 "튀어나옴" 방지** (`NotchController.swift` — "가끔씩 데스크톱 이동할때 syncnotch가 튀어나와서 다시 돌아가져")
   - 노치 패널 동작을 `[.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle, .transient]`로 고정(**`.moveToActiveSpace` 절대 없음**)하고, `activeSpaceDidChangeNotification` 직후와 90ms 뒤 두 번 `reassertSpacePinnedBehavior()`로 동작·프레임을 즉시 재고정한다.
11. **잠금화면 재생 카드 — 순수 리퀴드 글라스 `.clear`** (`LockScreenNowPlayingView.swift` — "잠금화면 이거 카드가 좀 뿌얛게 보여" / "순수 리퀴드 글라스 써줘")
   - macOS 26+에서 `NSGlassEffectView.style`을 뿌연 `.regular` → **결정처럼 맑은 `.clear`**로 바꾸고, 어두운 스크림·틴트·수동 흰 테두리·광택 오버레이를 모두 없앴다 — **100% 순수 Apple `NSGlassEffectView(.clear)`** 그 자체.

---

## 🌈 v2.5.5 — 다채로운 블렌딩 색 메시 + 진짜 색 굴절 물결 + 회색 팔레트·기본 HUD·지문 오탐·한/영 표시

1. **다채로운 블렌딩 색 메시 (`FluidMeshBackground` · `WallpaperMeshRichness`)** (`LiveLyricsWallpaperController.swift` · `Models.swift` · `SettingsStore.swift` · `Constants.swift` · `SettingsSections.swift`)
   - 큰 `0.57~0.66` normal 블롭 5개(서로 덮어쓰기)를 **작고 진한 보석 방울 8개(`radiusScale 0.31…0.48`, `alpha 0.62…0.78`)**로 바꾸고 Canvas의 **진짜 블렌드 모드**로 섞어요 — 깊은 바탕 3개(`normal`) + 빛나는 강조 5개(`screen` / `plusLighter`). 채도 부스트 `1.15 → 1.34`(색이 있는 색에만), 밝기 바닥 `0.16 → 0.22`.
   - 설정 → 배경화면 → **색 메시 색감**: **`앨범 색 다채롭게`(기본)** 은 표지 색 그대로, **`오로라·보색 확장`** 은 앨범의 지배 색상(H)에서 아날로그 ±28°·삼각/보색 +110° / −70° 리본 색을 합성해 단색·두 색 표지도 여러 빛깔 오로라 띠로 피어나요.
   - **“앨범에는 보라+회색이 있는데 배경은 보라뿐” 수정** (`AlbumPalette.swift` `meshPalette`): 채도 낮은 픽셀(회색·실버·차콜·크림)을 버리지 않고 밝기 3단계 **중성 버킷**에 면적으로 쌓아, 중성 영역이 12% 이상이면 5색 중 **1~2자리를 중성색 몫으로 예약**해요. `vivid()`는 `s ≥ 0.16`인 색에만 채도를 부스트하고 **중성색은 낮은 채도를 그대로 지켜** 미스트 실버그레이로 빛나요(보라로 물들지 않음).
2. **진짜 픽셀 색 굴절 · 프리즘 분산 물결 (`WaterRipple.metal`)** — “왜곡이 그림자만 있는 게 아니라 진짜로 색깔이 왜곡되면 좋겠음”
   - 그림자·무거운 흰 테두리(스페큘러 림 0.22)를 **전부 제거**하고, 확장하는 파문 밴드(**링 폭 ~52pt**) 전체에서 UV를 실제로 밀어내요: `disp = normal × sin(phase) × band × 26pt × strength` (기본 1.2에서 최대 약 31pt).
   - **RGB 크로마틱 분산**: R은 `disp × 1.18`, G는 `disp × 1.00`, B는 `disp × 0.82` 위치에서 샘플 → 파문 가장자리에 무지개빛 색 분산. 샘플 좌표는 화면 안으로 클램프해 검은 테두리 없음. 스페큘러는 **≤ 0.04**의 아주 옅은 유리 광택만, 밝기를 깎는 항은 0.
   - CI 워크플로에 **`default.metallib` · `syncnotchWaterRipple` MTLB 검증** 단계를 추가했어요.
3. **잠금하자마자 가짜 “지문 틀림” 완전 차단** (`LockScreenManager.swift`)
   - 잠금 직후 유예 **1.5 → 3.0초**, 로그 줄에 찍힌 시각이 `잠금 시작 + 1.0초`보다 이르면 무시, `/usr/bin/log stream` 감시를 잠금 **1.8초 뒤에 시작**(해제 즉시 취소). Touch ID 전원 버튼으로 잠글 때 0.5~2.5초 뒤에 찍히는 `APEventTouchIDNoMatch`를 아예 듣지 않아요.
4. **`기본` HUD 상단 들뜸 수정** (`NotchStyle.swift` `PillSilhouette` · `NotchRootView.swift`)
   - 검은 알약을 이제 **절대 변하지 않는 패널 캔버스(`fixedPanelFrame`) 위에** 그리고, `width · height · bottomRadius · topEarRadius`만 `animatableData`로 보간해 **경로만** 애니메이션해요. 알약 윗변은 항상 `rect.minY`(화면 맨 위)에 못 박혀 있어 표준 HUD 높이 스프링의 모든 프레임에서 들뜨지 않아요. 보조 알약 내용의 등장 스케일도 `anchor: .top`으로 고정.
5. **자동 실행(로그인) 시 아무 창도 열지 않음** (`AppDelegate.swift` · `LaunchAtLoginManager.swift`)
   - LaunchAgent plist가 `--launched-at-login` 인자를 넘기고, `kAEOpenApplication` + `keyAELaunchedAsLogInItem` AppleEvent도 감지해요. 로그인 자동 실행이면 설정 창 없이 노치·엔진·리스너만 조용히 시작하고, Finder·Spotlight·Dock으로 직접 열 때만 설정 창을 보여 줘요.
6. **키보드 입력 소스(한/영) 노치 반짝 표시** (`InputSourceMonitor.swift` · `NotchRootView.swift` `InputSourceNotchView` · `NotchController.swift` `PillAux.inputSource`)
   - `kTISNotifySelectedKeyboardInputSourceChanged`(Carbon, 권한 0)를 듣고 실제로 바뀔 때만 약 **1.1초** 노치 높이 그대로 넓어져요 — 왼쪽 하늘빛 `globe`, 오른쪽 흰색 12pt semibold **`두벌` / `세벌` / `ABC`**. 설정 → 일반 → 토글(기본 켜짐, 첫 상태 이벤트는 무시).

---

## 💥 v2.5.4 — 강한 트랙패드 햅틱(물리 강도 1.0) + 펼침 모션 블러 7.5pt

1. **강한 트랙패드 햅틱** (`StrongHapticEngine.swift` · `SettingsStore.swift` · `Constants.swift` · `NotchController.swift` · `NotchStyle.swift` · `LockScreenNowPlayingView.swift` — "햅틱 더 세게")
   - `MultitouchSupport.framework`의 Force Touch 액추에이터를 `dlopen`/`dlsym`으로 동적 로드(`MTActuatorCreateFromDeviceID` · `MTActuatorOpen` · `MTActuationCreateFromDictionary` · `MTActuatorActuate` · `MTActuatorClose`)해 macOS 기본 `NSHapticFeedbackManager`보다 또렷하고 묵직한 물리 클릭을 울려요.
   - **호버** 0.85×·12ms · **미세 틱** 0.65×·8ms · **포스 클릭** 1.0×·18ms — 모터 출력은 항상 **1.0 이하**로 클램프(사용자 세기 0.2…1.0), 연속 구동은 30ms 간격 제한.
   - 트랙패드가 없거나 액추에이터를 열지 못하거나 반환값이 0이 아니면 순정 `.levelChange`로 **자동 대체**(크래시 없음), 앱 종료 시 `shutdown()`이 `MTActuatorClose`로 핸들을 닫아요.
   - 설정 → 일반 → **트랙패드 햅틱**: 강한 햅틱 켜기/끄기(기본 켜짐) · 햅틱 강도 슬라이더(0.2…1.0, 기본 1.0) · **햅틱 테스트** 버튼(호버 → 포스 클릭).
2. **펼침 모션 블러가 눈에 보이게** (`NotchStyle.swift` · `NotchController.swift` — "그리고 블러는 안돼네 / 그 확장할때")
   - `NotchMotion.expandBlurRadius` **3 → 7.5pt**, `expandFocusBlur` **0.14 → 0.28초 easeOut**. 펼침이 시작되는 그 순간 `expandBlur = 7.5`를 동기로 바로 넣고 0.28초 동안 0pt로 걷어요. 접힘 블러는 항상 0pt.
3. **타이머 눈금자 슬라이더 + 또또또또또독 햅틱** (`TimerNotchView.swift` — "타이머 버튼으로 말고 좌우 슬라이더로 … 또또또또또독 햅틱")
   - 펼친 노치의 **⏱ 타이머 탭** 빠른 시작에서 `1/3/5/10/25분` 버튼을 없애고 **1…60분 가로 눈금자 슬라이더**(기본 5분)로 바꿨어요.
   - 5분마다 굵고 긴 오렌지 눈금, 1분마다 가는 보조 눈금, 가운데 오렌지 바늘 · 위에는 큰 모노스페이스 **`05:00`** 미리보기 · 둥근 오렌지 **`play.fill`** 시작 버튼 · 은은한 **`stopwatch`** 버튼.
   - 좌우로 드래그하면 눈금자가 부드럽게 흐르고, **정수 분이 바뀔 때마다 `StrongHapticEngine.thump(.scrubTick)`**(5의 배수는 더 또렷한 `.hover`)로 Apple Crown 느낌의 `또또또또또독` 촉감이 울려요.

---

## 🩹 v2.5.3 수정 — 잠금 오탐 제거 + 해제 아이콘 클리핑 + 지문/비밀번호 순서 + 고정 패널(들뜸 제거)

1. **잠그자마자 가짜 "지문 틀림" 제거** (`LockScreenManager.swift` — "이거 잠구고 나니깐 처음에 아무것도 안했는데 지문 틀렸다고 뜸")
   - `lockBeganAt` 기준 **잠금 시작 직후 1.5초 유예**(`postLockGracePeriod`)를 두고, 그 안에 도착하는 `APEventTouchIDNoMatch`·`INCORRECT password` 줄은 `lastTouchIDNoMatchAt`·`authFailureActive`를 건드리지 않고 통째로 무시해요. 잠그는 순간의 Touch ID 전원 버튼·이전 로그 버퍼가 만든 가짜 실패로 빨간 흔들림이 뜨지 않습니다.
2. **지문 vs 비밀번호 오답 순서 뒤바뀜 2중 방어** (`LockScreenManager.swift` — "그리고 그 비번 치다 일치하지 않은 지문 하면 비번 틀렸다 해")
   - `INCORRECT password`는 곧바로 발동하지 않고 **0.18초 예약**(`pendingPasswordFailureWork`)만 걸어 둬요. 그 사이 `APEventTouchIDNoMatch`가 도착하면 예약을 즉시 취소하고 지문 레드 흔들림으로 발동합니다.
   - 비밀번호 오답 흔들림이 이미 시작됐더라도(`< 0.85초`) 지문 불일치가 오면 `typedWhileLocked = false` · `authFailureWasTouchID = true`로 **실시간 교정**돼 지문 흔들림으로 바뀝니다. 지문 불일치 직후(`< 0.85초`)의 `INCORRECT password` 에코는 계속 무시하고, 예약 작업은 `stopLockedWatchers()`·`stop()`에서 취소합니다.
3. **해제 직후 아이콘이 줄어드는 노치 밖으로 남지 않는다** (`LockScreenNotchView.swift` · `NotchRootView.swift` — "잠금해제에서 다시 노치 사라질때 아이콘이 … 노치를 안따라가는거 같음")
   - 잠금 아이콘 전체(자물쇠 `lock.fill`/`lock.open.fill` · 체크 · Touch ID 소나 · 비밀번호 글리프)를 검은 알약과 **똑같은 `CompactNotchShape` 실루엣**(몸통 폭·아래 모서리 반지름·역라운드 이음새 `lockEarRadius`까지 동일)으로 클립해요.
   - `.postUnlockClosed` 동안 아이콘은 알약이 닫히는 스프링과 **같은 `NotchMotion.collapse` 커브**로 `scaleEffect 0.72` · `opacity 0` · 좌우 각각 `wingWidth × 0.9`pt 안쪽 이동 → 하드웨어 노치 안으로 매끄럽게 말려 들어가며 사라집니다.
4. **노치 들뜸·윗틈 원천 제거 — 고정 패널 프레임** (`NotchGeometry.swift` · `NotchController.swift` — "그 자꾸 들뜨는데 / 노치")
   - `NotchGeometry.fixedPanelFrame` = 가장 넓은 카드(`expandedWidth`) + 좌우 40pt 여유, 높이는 `max(펼침+가사 여유+그림자, 알람+그림자)`인 **단 하나의 고정 NSPanel 프레임**. 윗변은 항상 `screen.frame.maxY - topOffset`에 못 박혀 있어요.
   - 잠금 · 컴팩트 · 유휴 · HUD(기본/인라인) · 기기 연결 · 충전 · 타이머 · 펼침 · 알람 전환에서 **창의 origin·size를 아예 바꾸지 않으므로** WindowServer가 리사이즈 창을 한두 프레임 늦게 합성해 생기던 들뜸이 수학적으로 불가능합니다. 보이는 알약 바깥 투명 여백은 v2.5.2의 `visiblePillRect()` + `ignoresMouseEvents`로 그대로 클릭이 통과돼요.

---

## 🎨 v2.5.2 — 부드러운 노치 이음새 + 자동 재서명 + 메뉴 막대 클릭 통과 + 엣지 라이트/알람 다듬기

1. **노치 상단 이음새 — 부드러운 역라운드 (기본) ↔ 기존 직각** (`NotchStyle.swift` · `Models.swift` · `SettingsStore.swift` · `NotchRootView.swift` — "그리고 노치 이거 이음새인가 이거 부드럽게랑 기존 옵션 할 수 있도로고 해줘")
   - `NotchTopCornerStyle` (`smooth` = **부드러운 이음새 (역라운드)** · `straight` = **기존 직각**) + `SettingsKey.notchTopCornerStyle` — 설정 → 일반 → **노치 & 메뉴 막대 → 노치 상단 이음새** 세그먼트 선택.
   - boringNotch · 아이폰 다이나믹 아일랜드처럼 노치 위 좌우 모서리가 바깥 위쪽 베젤로 **오목하게 휘는 이차곡선 필렛**(`NotchSilhouettePath` · `NotchEar.compactRadius = 7pt` · `expandedRadius = 13pt`)으로 그려져 이음새가 사라져 보여요. 아래 모서리(원호)는 그대로.
   - 실루엣은 몸통보다 좌우 `topEarRadius`씩 넓고(배경·마스크·스트로크 모두 `silhouetteWidth = width + ear*2`, `alignment: .top` 중앙 정렬), `CompactNotchShape`/`ExpandedNotchShape`의 `animatableData`가 `(bottomRadius, topEarRadius)`를 함께 보간해 접힘 ↔ 펼침에서 이음새도 매끄럽게 자라요.
   - 컴팩트 · HUD/연결/충전 · 타이머/스톱워치 · 펼친 카드 · 알람(울림) · 잠금 알약 · 랩 글로우/헤일로까지 전부 적용(노치 없는 디스플레이의 떠 있는 알약은 제외).
2. **인앱 업데이트 자동 재서명 (`SyncNotch Local`)** (`UpdateManager.swift` — "업데이트할 때마다 권한이 초기화되지 않게")
   - 업데이터 스크립트가 새 번들을 설치하고 `xattr -cr`한 직후 `security find-identity -v -p codesigning`으로 키체인에 **`SyncNotch Local`** 코드 서명 인증서가 있는지 확인해, 있으면 `codesign --force --deep --sign "SyncNotch Local" /Applications/SyncNotch.app`으로 자동 재서명해요 → 서명이 업데이트마다 같아져 **화면 및 시스템 오디오 녹음 · 전체 디스크 접근 권한(TCC)**이 초기화되지 않아요. 인증서가 없으면 팝업·오류 없이 조용히 받은 그대로(ad-hoc) 열어요. 롤백 경로도 동일.
3. **엣지 라이트는 재생 중일 때만** (`EdgeGlowController.swift` — "그리고 노래 안나올때도 엣지에 빛이 없어야지")
   - `presence`(0…1) 페이드 프레즌스를 도입: 일시정지·정지는 **0.40초 easeOut**으로 가라앉아 0이 되면 창을 `orderOut`(0% GPU/CPU), 재생이 시작되면 **0.50초 easeOut**으로 떠올라요. 화면 가장자리 빛 알파와 노치 랩 글로우(`NotchWrapGlow`, 0이면 아예 그리지 않음) 모두에 곱해져 정지 중에는 어떤 빛도 남지 않아요.
4. **메뉴 막대 클릭 통과 — 투명 여백이 클릭을 가로채지 않는다** (`NotchController.swift` — "그리고 이거 노치앱 키면 메뉴 막대 터치를 못하는데")
   - `NSPanel`은 좌우 40pt 여유·그림자 여유 때문에 보이는 노치보다 커서, `ignoresMouseEvents = false`일 때 그 투명 영역이 옆 메뉴 막대 아이템 클릭을 먹었어요.
   - 이제 기본은 `ignoresMouseEvents = true`이고, `refreshMousePassthrough()`가 **실제로 보이는 검은 노치 영역**(`visiblePillRect()` — 컴팩트/유휴, 보조 알약, 타이머, 펼친 카드, 알람 카드, 잠금 알약) 안에 마우스가 있을 때만 `false`로 바꿔요. 80ms `pollHover` + 전역/로컬 `mouseMoved` 감시 + 상태 전환 시점에서 즉시 갱신, 누르거나 드래그하는 중(스크럽)에는 바꾸지 않아요.
5. **앨범 아트·스펙트럼 모핑이 카드와 같은 스프링으로** (`NotchController.swift` · `NotchRootView.swift` — "앨범이랑 스펙트럼은 축소에서 확장으로 갈때 그대로 이어져야지 … 제목이랑 재생바 그리고 다른 것보다 좀 느리게 나와")
   - 펼침 시작 때 날개 내용을 먼저 숨기던 `wingContentHidden`(0.075초 ease-in)과 0.075초 펼침 지연 · 0.12초 뒤 날개 등장 지연을 없앴어요. 이제 앨범 아트·6바 스펙트럼이 접힌 위치·크기에서 펼친 위치·크기로 알약 성장 · 제목/아티스트 · 재생바 · 컨트롤과 **똑같은 하나의 `NotchMotion.expand` / `collapse` 스프링**으로 끊김 없이 미끄러져요.
6. **더 또렷한 햅틱** (`NotchController.swift` · `NotchStyle.swift` · `LockScreenNowPlayingView.swift` — "그리고 햅틱 좀 세게 해줘")
   - 노치 호버 진입 촉각과 미세 탐색(0.5× · 0.25× · 정밀) 감도 단계 틱을 `.alignment` → **`.levelChange`**로 올려 포스터치가 더 묵직하고 또렷하게 울려요.
7. **알람(울림) 카드 — 위 하드웨어 노치에 녹아들고, 스누즈 없이 원형 아이콘 버튼만** (`TimerNotchView.swift` · `NotchRootView.swift` — "테두리 해서 이거 위에 기존에 있는 하드웨어 노치 그대로 들어나 그리고 타이머에는 스누즈 빼고 / 아이콘만 남겨줘")
   - 주황 키라인과 앰버 헤일로에 세로 알파 마스크(`RingTopFadeMask`: `notchHeight*0.45`까지 투명 → `notchHeight*0.95`에서 가득)를 씌워 화면 맨 위 하드웨어 노치·카메라 자리에는 주황 선이 전혀 걸치지 않고 좌우 낮은 변·아래쪽에서만 빛나요.
   - **스누즈 (+5분) 버튼 제거**, 글자 버튼을 아이폰 다이나믹 아일랜드식 **40×40pt 원형 아이콘 버튼**으로 교체: 왼쪽 주황 원형 `arrow.counterclockwise`(**다시**, 시계 앱 타이머는 `arrow.up.forward.app`), 오른쪽 짙은 회색 원형 `xmark`(**끄기**). 카드 높이 90 → 100pt.

---

## 🔧 v2.5.1 수정 — 지문 인식 실패가 비밀번호 오답으로 보이던 문제

("그리고 비밀번호 누르다 등록되지 않은 지문인식하면 비밀번호에서 틀렸다고 나와")

- **원인**: macOS 통합 로그는 등록되지 않은 지문을 읽으면 `APEventTouchIDNoMatch`를 남기고 **같은 밀리초 안에 `INCORRECT password`를 한 줄 더** 남겨요. 직전에 비밀번호를 입력해 비밀번호 모드(`typedWhileLocked`)로 떠 있던 상태에서 그 에코가 비밀번호 오답으로 처리돼, 지문 레드 흔들림 대신 비밀번호 오답으로 보였습니다.
- **수정** (`LockScreenManager.swift` · `LockScreenNotchView.swift`):
  - `APEventTouchIDNoMatch`가 오면 `lastTouchIDNoMatchAt`을 기록하고, `typedWhileLocked = false` · `authFailureWasTouchID = true`로 바꾼 뒤 오답 흔들림을 발동해요.
  - 바로 따라오는 `INCORRECT password`는 **직후 0.85초 안이면 통째로 무시**해 비밀번호 모드로 뒤집히거나 두 번 번쩍이지 않아요. 진짜 비밀번호 오답일 때만 `typedWhileLocked = true` · `authFailureWasTouchID = false`로 발동합니다.
  - 오답 연출(`authFailureActive`) 중 `authFailureWasTouchID`가 켜져 있으면, 직전에 비밀번호를 입력했어도 **항상 지문 레드 흔들림**으로 보여 줘요.

---

## ⏱️ v2.5.0 하이라이트 — 시계 타이머 + 아이폰 다이나믹 아일랜드 알람

1. **시계(Clock.app) 타이머 · 스톱워치 실시간 감지** (`ClockAppMonitor.swift` — "그리고 타이머나 알람이 울리거나 스톱워치 하면 뜨게 가능?")
   - 시계 앱 타이머는 공개 API가 없어 `mobiletimerd`의 Core Data 저장소(`~/Library/Group Containers/group.com.apple.mobiletimerd/local.sqlite`의 `ZMTCDTIMER`; 상태 2 = 일시정지, 3 = 실행, 4 = 울림)를 **읽기 전용**으로 읽고, 스톱워치는 `com.apple.mobiletimerd` 환경설정의 `MTStopwatches`를 읽어요(Apple 내부 형식이라 예상과 다르면 조용히 무시).
   - **1초마다 폴링하지만 `local.sqlite` + `-wal` · 환경설정 plist의 mtime·크기 서명이 그대로면 SQLite를 아예 열지 않아요** → 시계 앱을 안 쓰는 동안 CPU 0%.
   - 전체 디스크 접근 권한이 없거나 macOS가 스키마를 바꿔도 **크래시·오류 spam 없이** 상태만 바꿔요 — 설정 → 타이머에 **`연동됨` / `전체 디스크 접근 권한 필요`** + **`설정 열기`** 버튼. 컬럼은 이름으로 찾으므로 컬럼이 추가·변경돼도 안전하고, 아카이브도 실패하면 nil을 돌려줄 뿐이에요.
2. **권한 필요 없는 내장 타이머 · 스톱워치** (`BuiltInTimerStore.swift` — "그냥 일반 타이머 안됌?")
   - 설정 → 타이머와 **펼친 노치의 타이머 탭**에서 **1분 / 3분 / 5분 / 10분 / 25분 / 직접 입력**(`7`분, `1:30`, `90초`…)으로 바로 시작. Start / Pause / Resume / Reset / Stop + 스톱워치(시작·일시정지·리셋).
   - 벽시계(`endDate`) 기준이라 잠자기·앱 재시작 뒤에도 정확하고, 타이머가 도는 동안에만 0.1초 틱이 돌아요. 멈춰 있으면 0% CPU.
   - `00:00`이 되면 `UNUserNotificationCenter` 로컬 알림을 예약하고 조용한 **`Glass` 차임**을 한 번 울린 뒤 알람 UI로 전환해요(권한이 거부돼도 조용히 동작).
3. **아이폰 다이나믹 아일랜드 타이머 · 알람 UI** (`TimerNotchView.swift` — "그리고 울릴때 다이나믹 아일랜드 알람 애니메이셔 검색해서 적용")
   - **컴팩트 실행 중**: 왼쪽 날개에 **주황 원형 진행 링**(남은 시간 호 + 앰버 글로우, 스톱워치는 `stopwatch` 아이콘) · 오른쪽 날개에 **모노스페이스 카운트다운 `04:59`**(스톱워치 `01:23.4`)를 Apple 오렌지 `#FF9F0A`로.
   - **펼친 카드(타이머 탭)**: 왼쪽 날개의 `♪ / ⏱` 탭으로 음악 ↔ 타이머 전환. 큰 표 형식 카운트다운 + 진행 막대 + **Pause/Resume 주황 버튼 · 취소 ✕ 회색 버튼**. 아무것도 없을 땐 빠른 시작 프리셋이 보여요.
   - **알람 울림**: 노치가 주황 키라인 + 앰버 헤일로로 부드럽게 넓어지고, 벨(`bell.fill`)이 **애플 다이나믹 아일랜드 감쇠 회전 키프레임 `[0, 20, -15, 12.5, -10, 10, -7.5, 7.5, -5, 5, 0]`도**를 약 1.8초마다 반복하며 흔들려요. "타이머 종료" 글자는 **scale + blur + opacity** 팝인, 버튼은 주황 **다시** + 회색 **끄기** (v2.5.2부터 스누즈 없이 40pt 원형 아이콘 버튼만).
   - 설정 → 타이머의 **`타이머 알람 미리보기`** 버튼으로 이 벨 흔들림을 언제든 12초간 재생해 볼 수 있어요.
4. **유휴 실루엣 규칙 유지 (v2.4.4 연장)**
   - 음악도 없고 타이머·스톱워치·알람도 없으면 노치는 여전히 맨 하드웨어 실루엣만 남아요. 음악과 타이머가 둘 다 있으면 더 새로운 쪽을 컴팩트에 보여 주고, **울리는 알람은 항상 음악보다 우선**해요.

---

## 🌊 v2.4.4 하이라이트 — VSync 60fps 유영 배경 + 맑은 유리 물결

1. **맑고 또렷한 유리 물결 파문** (`WaterRipple.metal` — "물결 왜곡 안 돼는데" 수정)
   - v2.4.3에서 그림자 골을 없앤 뒤 +3~6% 하이라이트만 남아 매끄러운 그라데이션 위에서 파문이 사실상 보이지 않던 문제를 고쳤다. **어두운 그림자 골(음수 밝기)은 여전히 0**.
   - 본 파문을 더 좁고(`sigma = 20 + 18·life01`) 강하게(`kRippleMaxAmp = 38pt`) 만들어 선명한 유리 링처럼 퍼지고, 바로 뒤를 따라오는 두 번째 조화 파문도 더 좁게 붙였다.
   - 마루에 밝고 깨끗한 **진주빛 유리 스페큘러 림**을 더한다: `spec = pow(max(cos(phase), 0), 2.5) · band · fade · decay` → `color += mix(white, tint, 0.25) · spec · 0.22 · gain`. 탁한 초록 그림자 없이 실제 유리·물이 빛을 받는 느낌.
   - 크로마틱 분산을 `2.6pt × gain × crestAmount`로 키우고 최대 변위 64pt(`maxSampleOffset` 72pt)로 넓혀 어떤 파형에서도 잘리지 않는다.
   - 저음 파문 간격(`rippleCooldown`)을 0.48 → 0.36초로 줄여 박자감 있게 터진다.
2. **진짜 VSync 60fps + 활발하게 헤엄치는 색 메시** (`LiveLyricsWallpaperController.swift` — "배경화면 그대로 뚝뚝 움직여 … 더 활발하게" 수정)
   - `Timer(36fps)`를 제거하고 `FluidMeshBackground` 안의 `TimelineView(.animation(minimumInterval: 1/60, paused: !animating))`가 `FluidMeshClock.phase(at:)`를 매 VSync 프레임 진행시킨다 — 120Hz ProMotion에서 정확한 2:1(60fps) 리듬으로 저더 없이 매끄럽다.
   - 블롭 소용돌이 속도 0.21 → 0.50 rad/s(약 2.4배) + 궤도·반경 확장. 《전설》의 노랑 + 파랑 같은 5색이 화면 곳곳을 헤엄치며 활발히 교차·소용돌이친다.
   - 정적 블러 앨범 표지 배경도 `움직임 ON`이면 아주 느린 회전(±1.1°) + 스케일 호흡(1.065…1.105)으로 은은하게 숨 쉰다(`BreathingAmbientImage` · `AmbientBreathClock`).
   - `occluded` · `!isPlaying` · `!motionEnabled` 중 하나라도 해당하면 TimelineView가 paused로 멈춘다 — **정확히 0 fps**, 멈췄다 돌아와도 위상이 튀지 않고 이어진다.
3. **Touch ID 실패 시 즉시 지문 아이콘으로 복귀** (`LockScreenManager.swift` — "비밀번호 치다 다시 지문으로 넘어가면 그대로 다시 비밀번호로 떠" 수정)
   - 잠금 중 전용 로그 스트림에서 `APEventTouchIDNoMatch`가 감지되면 비밀번호 모드(`typedWhileLocked`)를 **즉시 false로 되돌려** 오른쪽 날개가 지문 아이콘으로 바로 전환된다(빨갛게 번쩍이며 흔들리는 지문이 보인다).
   - 키 입력 유휴 타임아웃을 12초 → **6초**로 줄여 지문으로 돌아가는 반응을 더 빠르게 했다.
4. **비밀번호로 해제하면 지문 성공 아이콘으로 안 바뀜** (`LockScreenManager.swift` · `LockScreenNotchView.swift` — "잠금해제 비밀번호로 하면 지문인식으로 성공 했다고 떠" 수정)
   - 해제 순간 `lastUnlockWasPassword = typedWhileLocked`를 스냅샷하고 `.unlocking` · `.flash` · `.postUnlockClosed` 동안 유지해, 비밀번호로 풀면 흰 지문 완료(`TouchIDDuoView completing`) 대신 **깔끔한 해제(`lock.open.fill` + 흰 체크)** 로 이어진다. `.postUnlockClosed → nil`이 된 뒤에만 false로 리셋.
5. **오답 흔들림을 더 길고 느리게** (`LockScreenNotchView.swift` — "감속을 좀 더 늦춰서 애니메이션을 좀 더 길게" 수정)
   - 곡선을 `12.0 · exp(-6.2·t) · sin(2π·4.6·t)`(0.58초) → **`13.0 · exp(-3.8·t) · sin(2π·4.2·t)`(0.90초)** 로 바꿔 꼬리가 더 길고 감속이 더 천천히 잦아든다.
   - 애플 레드(`#FF453A`) 플래시 유지 0.82초 + 부드러운 0.40초 페이드(전체 1.22초)로 흔들림과 리듬을 맞췄다.
6. **오답·해제 순간 노치 알약이 살짝 굵어짐(swell)** (`NotchRootView.swift` — "노치 위로 좀 굵어지게 (틀리면 굵어지게 그리고 해제할때도)" 수정)
   - 오답 흔들림(`authFailureActive`)과 해제 성공(`.unlocking` · `.flash`) 동안 알약+아이콘 전체가 **`scaleEffect(x: 1.055, y: 1.14, anchor: .top)`** 로 부드럽게 부풀었다가 연출이 끝나며 1.0으로 돌아온다. `anchor: .top`이라 상단 베젤(`y = 0`)에 그대로 붙어 있고 좌우·아래로만 굵어진다.
   - 같은 60fps TimelineView(`pillAnimating`)가 흔들림과 굵어짐을 함께 그리며, 평소에는 paused(0 fps).
7. **재생 중일 때만: 라이브 바탕화면 등장/퇴장 + 노치 컴기** (`LiveLyricsWallpaperController.swift` · `NotchRootView.swift` — "배경화면이랑 노치엔 아무것도 띄우지마 … 노래를 틀면 배경화면이 적용되게" 수정)
   - **일시정지·유휴(`!isPlaying`)** 이면 라이브 바탕화면을 완전히 숨긴다 — 창 불투명도를 **0.45초** 동안 부드럽게 페이드아웃한 뒤 `orderOut` → **0% CPU/GPU**.
   - 같은 순간 노치도 **하드웨어 노치 실루엣**(`m.notchWidth` · 모서리 12pt)만 남기고 앨범 아트·스펙트럼·가사 알약을 내힌다(호버 중이거나 HUD·기기·충전 알약, 잠금 UI, 펼진 카드가 있으면 평소처럼 보임).
   - **재생이 시작(false→true)** 되면 라이브 바탕화면이 **애플뮤직 스타일 크로스페이드 + 살짝 줌인**: `alphaValue 0→1` + `scaleEffect 1.045→1.0` 을 **0.65초 easeOut**으로 부드럽게 드러난다.
8. **노치 호버 진입 햅틱** (`NotchController.swift` — "마우스를 노치 위로 올리면 햅틱")
   - `.normal` 모드에서 마우스가 노치 위로 새로 들어오는 순간(`isHovered false→true`) **`NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)`** 한 번.
   - **0.18초 디바운스**로 가장자리에서 살짝 들락날락해도 연타하지 않는다.

---

## 🔴 v2.4.3 하이라이트 — 오답 레드 흔들림 + 키보드 → 비밀번호 전환

1. **지문·비밀번호가 틀리면 노치 알약이 좌우로 흔들림** (`LockScreenManager.swift` · `LockScreenNotchView.swift` · `NotchRootView.swift`)
   - 감쇠 사인 곡선 그대로: **`dx(t) = 12.0 × exp(-6.2 × t) × sin(2π × 4.6 × t)`, `t ∈ [0, 0.58]`초** — 처음엔 활발하게(±9pt 안팎) 좌우로 움직이다가 지수가 감쇠하며 0.58초에 정확히 0으로 멈춘다.
   - 잠금 중일 때만 `/usr/bin/log stream --style compact --predicate 'eventMessage CONTAINS[c] "APEventTouchIDNoMatch" OR eventMessage CONTAINS[c] "INCORRECT password"'` 프로세스를 띄워 Touch ID 불일치·비밀번호 오답을 지켜본다. **잠금 해제 즉시 `terminate()` → 잠금 해제 상태에서는 0% 배터리**. macOS가 로그를 막거나 안 보내도 조용히 넘어간다.
   - 0.45초 디바운스로 한 번 틀린 지문이 로그 여러 줄로 여러 번 번쩍이지 않는다. 흔들림은 `TimelineView(.animation(paused:))`로 연출 중에만 60fps, 평소에는 정지.
2. **동시에 지문/비밀번호 연출이 애플 레드(#FF453A)로 플래시**
   - Touch ID 지문 베이스(애주르 블루)와 소나 펄스 링(시안)이 **Apple Red `#FF453A`**로 물들고, 비밀번호 모드에서는 `@ # $ %` 글리프가 흰색 → 레드로 물든다.
   - 흔들리는 0.58초 동안 꽉 찬 레드 유지 → 그 뒤 0.42초 동안 smoothstep으로 원래 기본색으로 잦아든다(부드러운 레드 글로우 그림자 포함).
3. **키보드로 아무 키나 누르면 Touch ID → 비밀번호 마스크 애니메이션으로 교차 전환**
   - 잠금 중에만 0.25초 간격으로 **`CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)`** 만 폴링 — **언제 키를 눌렀는지만** 보고 **무슨 키인지는 전혀 읽지 않는다**(키로깅 없음 · 추가 권한 없음).
   - 키 입력이 감지되면 오른쪽 날개가 0.32초 easeInOut으로 Touch ID 지문 소나 → 비밀번호 마스크 글리프(`@ → # → $ → %`)로 바뀐다. 잠금 해제 시, 또는 마지막 키 입력 뒤 약 12초가 지나면 기본 연출로 돌아온다.
4. **새 설정 2개** (설정 → 잠금화면 → `오답 흔들림 · 키 입력 감지`)
   - **`오답 흔들림 사용`**(`lockScreenAuthFailureShakeEnabled`, 기본 켜짐) + **`오답 흔들림 미리보기`** 버튼(맥을 잠그지 않고 약 2.5초 잠금 연출을 보여 준 뒤 그 안에서 한 번 흔들려요)
   - **`키 입력 시 비밀번호 애니메이션으로 전환`**(`lockScreenAutoSwitchToPasswordOnType`, 기본 켜짐)
5. **에어팟 · 충전 알림 배너 정리** (v2.4.3 — Junwoo 실사용 스크린샷 버그)
   - **에어팟 연결 배너**: 오른쪽 `기기 이름 / 연결됨` 텍스트를 노치 높이 안에서 세로 가운데 정렬(11.5pt semibold 타이틀 + 9.5pt medium 서브타이틀, 간격 1pt)하고 오른쪽 모서리에서 14pt 띄워 위 베젤·노치에 붙지 않게 했다. 왼쪽 펄스 링은 `ConnectPulseRing(maxDiameter: notchHeight - 2)`로 노치 높이 안에서만 커져 위아래로 잘리지 않는다.
   - **둥근 모서리**: 단일 행 인라인 알약(컴팩트 · 인라인 HUD · 기기 연결 · 충전)의 아래 모서리를 기존 12pt 이차곡선 → **16pt + 두 변에 정확히 접하는 진짜 원호**(`CompactNotchShape.addArc(tangent1End:tangent2End:radius:)`)로 바꿔 각져 보이지 않게 했다.
   - **충전 중 배너**도 같은 11.5pt 타이포 · 세로 가운데 정렬 · 오른쪽 14pt 여백 · 16pt 모서리를 공유한다.
6. **노치 세게 클릭 (Force Click)** — `설정 → 일반 → 노치 세게 클릭 (Force Click)`
   - `NotchForceClickAction`(v2.4.3): `사용 안 함` · `재생 / 일시정지`(기본) · `다음 곡` · `이전 곡` · `좋아요(★) 토글` · `라이브 가사 바탕화면 켜기/끄기` · `SyncNotch 설정 열기` — `SettingsKey.notchForceClickAction`으로 저장.
   - `NotchController`가 로컬 `.pressure` 모니터로 압력 단계가 **`stage 1 → 2`로 넘어가는 순간 한 번만**(커서가 노치 알약·펼친 카드 안에 있을 때) `NSHapticFeedbackManager.perform(.generic)` 촉각 틱과 함께 선택한 동작을 실행한다.
   - 진행 막대(스크럽 바) 위에서의 Force Click은 전역 동작을 실행하지 않고 **기본 0.25× 정밀 미세 탐색**으로만 쓰인다.
7. **iOS 스타일 미세 탐색 (Fine Scrubbing)** — 펼친 노치 진행 막대 + 잠금화면 리퀴드 글래스 카드 진행 막대
   - 드래그 중인 지점 위에 **시간 툴팁(`m:ss`)** 이 떠서 어디로 가는지 바로 보인다.
   - **세로 거리 감도**: `< 24pt → 1.0×` · `24…60pt → 0.5×`(`1:23 · 0.5×`) · `> 60pt → 0.25×`(`1:23 · 0.25×`).
   - **Force Click(`stage == 2`)**으로 막대를 누른 채 세게 누르면 포인터를 움직이지 않아도 즉시 **0.25× 정밀 모드**로 고정되고 툴팁이 `1:23 · 정밀 0.25×`로 바뀐다.
   - 감도 단계가 바뀔 때마다 `.alignment` 촉각 틱 한 번. 실제 `engine.seek(...)`은 손을 놀 때 한 번만 커밋해서 드래그 중 소리가 끊기지 않는다.
   - 펼친 카드에서 미세 탐색하느라 마우스가 카드 밖으로 나가도 스크럽이 끝날 때까지 노치가 접히지 않는다.
8. **물결 왜곡 맑게 업그레이드** (`WaterRipple.metal` — "그림자만 있어서 저퀄 같아" 수정)
   - **어두운 그림자 골 제거**: 밝기를 -15%까지 끌어내리던 음수 코스틱을 없애고, 마루에만 아주 옅은 스페큘러 하이라이트(+0~6%)만 남겼다.
   - **순수 광학 굴절**: 매끄러운 가우시안 엔벨로프로 배경·가사가 맑은 물처럼 부드럽게 휜다.
   - **크로마틱 분산**: 마루(crest)에서만 파동 법선 방향으로 R/G/B를 ~1.6pt × waveStrength 어긋나게 샘플해 미세한 무지개 광택을 더했다.
9. **흐르는 색 메시 부드럽게** (`FluidMeshClock` — "배경이 뚝뚝 움직이는 것 같아" 수정)
   - 구동 주기를 18fps → **36fps(≈ 0.028s 간격)** 로 올려 120Hz ProMotion 맥북프로 14에서도 색 메시가 끊김 없이 흐른다. 창이 다른 앱에 완전히 가려지거나 멈추면 그대로 **0 fps**로 정지한다.

---

## 🧊 v2.4.2 하이라이트 — 정품 Apple Liquid Glass 잠금 카드 (iOS 26 4행 1:1)

1. **진짜 Apple Liquid Glass API** (`LockScreenNowPlayingView.swift`)
   - macOS 26+ 에서는 AppKit **`NSGlassEffectView`**(`.regular` · `cornerRadius 28` · `if #available(macOS 26.0, *)`)로 카드 표면을 그린다. 실제 배경화면 색이 유리를 통해 밝고 선명하게 굴절·블러된다.
   - v2.4.0의 짙은 다크 스크림(0.30/0.20) 과 앨범 강조색 라디얼 틴트 박스를 걷어내고, **아주 옅은 가독성 그라데이션(검정 0.10→0.04) + 윗면 스페큘러 광택 + 0.8pt 헤어라인 스페큘러 엣지 + 안쪽 상단 하이라이트 헤어라인**만 남겼다.
   - macOS 14~15 에서만 기존 `NSVisualEffectView(.hudWindow)` 폴백(스크림·틴트 포함 v2.4.0 룩)으로 내려간다.
2. **iOS 26 잠금화면 '지금 재생 중' 4행 레이아웃 1:1** (카드 412×198pt · 모서리 28pt continuous · 아이폰 실측값)
   - **행 1**: 54×54pt 앨범 표지(모서리 11) · 17pt 굵은 흰색 제목 · 14pt 흰색 68% 가수 · 오른쪽 끝 은은한 흰색 6바 스펙트럼
   - **행 2**: 캡슐 진행 막대(7pt) — **누르고 드래그해 탐색(seek)**, 왼쪽 경과 `0:06` · 오른쪽 남은 시간 `-3:30` 이 막대와 한 줄
   - **행 3**: ★ 즐겨찾기(평소엔 회색 단색 별 → 좋아요면 노란 별) · ◀◀ · ❚❚/▶(원형 배경 없는 더 큰 가운데 컨트롤) · ▶▶ · AirPlay(`airplayaudio`, 기존 사운드 출력 설정 열기) — 5개 균등 배치(중심 간격 85pt)
   - **행 4**: 카드 안 **음량 슬라이더** — `speaker.fill` + 캡슐 막대 + `speaker.wave.3.fill`, `SystemControls`(CoreAudio) 시스템 음량에 실시간 연결 · 드래그 조절
   - 싱크 가사 한 줄은 v2.4.0처럼 **유리 카드 바깥 위**에 그대로 둔다(카드 자체는 순수 유리).
3. **카드 위치 · 아래 여유 설정** (v2.4.2 — 설정 → 잠금화면)
   - **`카드 위치`**(`lockScreenCardPosition`): `왼쪽 아래`(leading) · `가운데 아래`(center, 기본) · `오른쪽 아래`(trailing) — 왼쪽/오른쪽 아래는 화면 가장자리에서 48pt 여백.
   - **`아래 여유`** 슬라이더(`lockScreenCardBottomOffset`, 24…240pt, 기본 64pt) + `기본 64pt` 되돌리기 버튼. 바꾸는 즉시 카드 창(미리보기 중 포함)이 바로 움직인다.
4. **앨범 표지를 누르면 잠금화면 전체가 앨범 배경으로** (v2.4.2)
   - 카드 안 54×54 앨범 표지를 클릭하면 `isFullArtExpanded`가 토글되어, 카드 창 **바로 아래**(같은 레벨 400 · 같은 SkyLight 잠금 space, 항상 카드보다 뒤)에 전용 전체 화면 창이 깔린다.
   - 화면 전체를 앨범 표지 블러·약간 어둡게 깐 앰비언트가 하드 엣지·검은 띠 없이 채우고, 카드 영역 위 빈 공간 가운데에 또렷한 큰 앨범 표지(둥근 모서리 28pt + 부드러운 그림자)가 스프링으로 떠오른다.
   - 배경 아무 곳이나 누르거나 카드의 앨범 표지를 다시 누르면 접히고, 잠금 해제 · 카드 숨김 때도 자동으로 `false`로 돌아가 space에서 분리된다.
5. **노치 HUD 다듬기** (v2.4.2 — Junwoo 실사용 버그)
   - **기본 HUD 위쪽 틈 깜빡임**: `NotchController.applyFrame`이 창 윗변을 화면 맨 위에 오차 없이 못 박고(`target.maxY == 화면 맨 위`), `NSAnimationContext` duration 0 · 묵시적 애니메이션 끔으로 창 프레임을 한 번에 적용한 뒤 호스팅 뷰를 즉시 다시 배치한다.
   - **인라인 HUD 아이콘 잘림/깜빡임**: `inlineBody`의 왼쪽 날개를 알약이 자라는 만큼 늘어나는 유연한 슬롯으로 바꾸고 아이콘을 고정 컨테이너(높이 = 노치 높이 · leading 정렬 · 왼쪽 14pt 인셋)에 두어, 컴팩트 ↔ 인라인 전환 중에도 마스크 가장자리에 걸려 잘리지 않는다. 오른쪽 날개(막대 + %)도 오른쪽 끝에 붙어 자연스럽게 드러난다.

---

## 🎨 v2.4.1 하이라이트 — 흐르는 색 메시 멀티컬러(색상 다양성 우선)

1. **`AlbumPaletteExtractor.meshPalette` 색상 다양성 우선 양자화** (`Sources/SyncNotch/AlbumPalette.swift`)
   - **증상**: 잔나비 《전설》처럼 넓은 노란 배경 + 작은 파란 머리카락인 표지에서 색 메시가 **노란 단색**처럼 보였다. v2.4.0의 `위·아래·왼·오른쪽 구역 평균`이 넓은 노란색에 파란 강조색을 통째로 묻어 버렸기 때문.
   - **고침**: 표지를 48×48 RGBA로 다운샘플링 → 검정·흰색·저채도 픽셀 제외 → **24개 색상(Hue) 버킷**에 `채도^1.3 × 선명도(vibrancy)` 가중치로 누적 → 무거운 버킷부터 **Δhue ≥ 36°**를 지키며 최대 5색 선택 → 남는 자리는 **RGB 거리 ≥ 0.22** 보조 색, 그다음 밝기·채도 변주로 채운다.
   - 《전설》 = **노랑(#FFB000 계열) + 파랑(#2E55A9 계열)** 이 함께 뽑히고, 각 색의 밝은/진한 변주가 나머지 자리를 채운다. 뉴진스처럼 원래 다채로운 표지는 5가지 다른 색상이 그대로 나온다.
   - **흑백 표지**(wave to earth 《0.1 flaws and all.》)는 선명한 픽셀 비율이 6% 미만이면 **중성 회색 톤 5단계**로 깔끔하게 폴백한다.
2. **`FluidMeshBackground` 선명도·겹침 강화** (`LiveLyricsWallpaperController.swift`)
   - 블롭 색을 HSB로 살짝 채도 부스트(×1.15, 클램프)하고, 코어 불투명도를 올렸다(강조색 0.74~0.84 → 0.85~0.96). 방사형 그라데이션에 중간 정지점(0.34 · 0.68)을 넣어 색 띠가 또렷하게 겹쳐 흐른다.
   - 궤도·반경을 조금 넓혀 5색이 화면 곳곳에서 고루 만난다.

---

## 🆕 v2.4 하이라이트 — 잠금화면 리퀴드 글래스 재생 카드

1. **잠금화면 리퀴드 글래스 Now Playing 카드** (`LockScreenNowPlayingView.swift` · `LockScreenNowPlayingController.swift`) — 아이폰 잠금 화면처럼 화면 아래 가운데(아래 여유 64pt · 폭 412pt · 모서리 24pt continuous)에 반투명 유리 카드가 스프링으로 떠오른다. macOS 27의 움직이는 배경·시계는 그대로 두고 그 앞에 카드만 얹는다(배경화면 토글은 건드리지 않음).
   - 진짜 macOS 유리 재질 `NSVisualEffectView(.hudWindow · behindWindow · active)` + 옅은 다크 스크림 + 앨범 강조색 라디얼 틴트 + 유리 윗면 스페큘러 광택 + 얇은 흰색 모서리 스트로크 + `Color.white.opacity(0.24)` 안쪽 상단 하이라이트 헤어라인.
   - **행 1**: 52pt 둥근 앨범 표지(cornerRadius 10) · 흰색 곡 제목 · 회색 가수 · 작은 6바 실시간 스펙트럼.
   - **행 2**: 캡슐 진행 막대 · 경과(`0:58`) · 남은 시간(`-3:04`) — `PlayerEngine.position`을 20fps로 따라간다.
   - **행 3**: `backward.fill` · 반투명 원형 `pause.fill/play.fill` · `forward.fill` · 즐겨찾기 `star` — `PlayerEngine` 명령에 바로 연결, `AppleBounceButtonStyle` 바운스.
   - 카드 위: 설정이 켜져 있고 가사가 있으면 현재 구간 싱크 가사 한 줄(흰색 · 부드러운 페이드).
   - 노치와 **같은** `NotchSkyLight` 잠금 화면 space(레벨 400)에 자기 창을 따로 붙이고, `isLocked && lockScreenNowPlayingEnabled && hasTrack`(일시정지 포함) 또는 미리보기일 때만 표시한다. 잠금 해제 즉시 페이드아웃(0.22초) → space 분리 → 창 내림·호스팅 뷰 해제로 데스크톱에 남지 않는다.
2. **새 설정 2개** (설정 → 잠금화면): `잠금화면 재생 카드 (기본 켜짐)` · `카드 위에 싱크 가사 한 줄 (기본 켜짐)` + **`잠금화면 재생 카드 미리보기`** 버튼(약 3.2초, 맥을 잠그지 않고 카드만 보여 줌 — 홈 미리보기·메뉴 막대 잠금 화면 메뉴에도 있음).
3. **더 물결다워진 Metal 물방울 왜곡** (`WaterRipple.metal` · `WaterRippleShader.swift`): 기본 굴절 변위를 v2.3.3의 약 2.4배(`11.5pt → 28pt`)로 키우고, 물결 밴드를 더 넓고 유기적으로(`sigma 24+16 → 34+24`), 본 파문 뒤를 따라오는 **두 번째 조화 파문(secondary trailing harmonic)**을 더해 물결이 겹겹이 출렁인다. 코스틱 마루 밝기도 ±15~19%로 살짝 올림(하드한 선 없음). 새 설정: **`물방울 물결 왜곡`**(`wallpaperRippleEnabled`, 기본 켜짐) · **`물결 강도`** 슬라이더(`wallpaperRippleStrength` 0.2…2.0x, 기본 **1.2x**).
4. **애플뮤직 스타일 흐르는 색 메시 배경** (`FluidMeshClock` · `FluidMeshBackground` · `AlbumPaletteExtractor.meshPalette`): 앨범 표지에서 **5가지 색**을 뽑아(v2.4.0은 대표색 · 위 · 아래 · 왼쪽 · 오른쪽 구역 평균 → **v2.4.1에서 색상 다양성 우선 양자화로 교체**),  GPU 가속 `Canvas` 한 장에 5개의 큰 방사형 그라데이션 블롭이 서로 다른 궤도·속도로 천천히 소용돌이치며 경계 없이 섞이는 색 메시를 그린다(정적인 블러 사진이 아니라 색이 살아 움직임). 새 설정(설정 → 배경화면): **`배경 스타일`**(`wallpaperBackgroundStyle` — `흐르는 색 메시 · 애플뮤직 스타일` 기본 / `정적 블러 앨범 표지`) · **`흐르는 색 메시 움직임`**(`wallpaperMotionEnabled`, 기본 켜짐 — 끄면 그 자리에서 정지). 색 메시 위에도 물방울 물결 왜곡이 그대로 걸린다.
5. **배터리·에너지 최적화** (macOS 배터리 메뉴의 `많은 에너지를 사용 중: SyncNotch` 대응)
   - **가려진 창은 0 fps**: `LiveLyricsWallpaperController` · `EdgeGlowController`가 `NSWindow.didChangeOcclusionStateNotification`을 감시해, 데스크톱 창이 다른 앱 창에 **완전히 덮이면** 색 메시 타이머·물결 `TimelineView`·가사 호흡·엣지 라이트 에너지/스윕 발행을 전부 멈추고, 데스크톱이 다시 보이는 순간부터 매끄럽게 재개한다.
   - **스펙트럼 22Hz 스로틀 + 유휴 캡처 중단** (`SpectrumEngine`): `@Published bars` 발행을 22Hz(실시간 캡처 최대 ~24Hz)로 제한하고 같은 값·휴지 상태 중복 발행을 생략. 일시정지가 **4초** 넘게 이어지면 ScreenCaptureKit `SCStream`을 깨끗이 멈추고, 다시 재생하면 자동으로 조용히 재시작한다.
   - **PlayerEngine 폴링 다이어트**: `com.apple.Music.playerInfo` 알림이 1차 신호, 폴링은 드리프트 보정만 — 재생 중 **2.2초**, 일시정지·정지 중 **7초** 간격. 20fps 타임라인 보간 타이머도 **재생 중에만** 돈다(일시정지 중 깨움 0회).
   - **색 메시 18fps**: 천천히 소용돌이치는 색 메시는 15–20fps로 충분해 60fps 대비 GPU를 3–4배 절약하고, 파문·카라오케처럼 실제로 보이는 순간에만 60fps/20fps로 민첩하게 돈다.
6. **노치 둘레 글로우 레이아웃 수정** (`NotchRootView` · `NotchWrapGlow`): `NotchWrapGlow`를 알약의 ZStack 형제에서 **`.background(alignment: .top)`**으로 옮기고 내부 프레임을 `.top` 정렬해, 글로우가 왼쪽·오른쪽·아래로만 번지고 확장/축소 애니메이션 중에도 알약 윗면이 항상 하드웨어 베젤(y = 0)에 붙어 있게 했다(예전에는 글로우 프레임 높이가 레이아웃을 밀어 노치 위에 틈이 남았다).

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
  - **잠금화면 재생 카드 (v2.4.0 · 리퀴드 글래스)**: 잠금 중이면서 `잠금화면 재생 카드` 설정이 켜져 있고 곡이 있으면(일시정지 포함) 화면 아래 가운데에 유리 Now Playing 카드를 따로 띄운다. 노치 모드(`숨김` ↔ `잠금화면 노치 UI`)와 별개로 동작하고, `잠금화면 재생 카드 미리보기` 버튼으로 맥을 잠그지 않고 3.2초간 확인할 수 있다.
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
   ├─ LockScreenNowPlayingView.swift · LockScreenNowPlayingController.swift  v2.4.2 잠금화면 정품 Liquid Glass 재생 카드(NSGlassEffectView · iOS 26 4행 · 진행/음량 드래그 · SkyLight 창 · 미리보기)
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
   ├─ BuiltInTimerStore.swift · ClockAppMonitor.swift  v2.5.0 내장 타이머/스톱워치 엔진(로컬 알림 · Glass 차임 · 상태 복원) · 시계(Clock.app) ZMTCDTIMER/MTStopwatches 읽기 전용 감시
   ├─ TimerNotchView.swift · TimerSettingsSection.swift  v2.5.0 다이나믹 아일랜드 타이머·알람 UI(진행 링 · 벨 키프레임 · 스누즈/다시/끄기 · 탭 전환) · 설정 → 타이머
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
| **전체 디스크 접근 권한** | (선택) 시계 앱 타이머·스톱워치를 읽으려면 시스템 설정 → 개인정보 보호 및 보안 → 전체 디스크 접근 권한에서 SyncNotch 켜기 | 시계 앱 연동만 '전체 디스크 접근 권한 필요'로 표시되고, 내장 타이머·스톱워치는 그대로 동작 |
| **알림** | 내장 타이머를 처음 시작할 때 | 앱 안 알람 카드와 차임으로만 알림 |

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
