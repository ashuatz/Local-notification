# LocalNotification (`cln/1`)
<img width="2463" height="1437" alt="image" src="https://github.com/user-attachments/assets/7a4bc567-b834-4139-befe-06d6972fd4c5" />

> Claude Code / Codex CLI 작업이 끝나면 같은 LAN의 PC·Android로 알림을 보내고, **답장 1개**로 세션을 이어가는 **로컬 전용(무클라우드)** 도구.

![CI](https://github.com/ashuatz/Local-notification/actions/workflows/ci.yml/badge.svg)

LocalSend처럼 **PC 자체가 서버(Hub)** 가 되어 LAN에서 자동 발견되고, Happy처럼 **LLM 세션 단위 알림**을 다룹니다. 클라우드·릴레이·계정·FCM 없이 같은 Wi-Fi에서만 동작합니다.

---

## 핵심 기능

- **완료 알림** — Claude/Codex가 턴을 끝내면 자동으로 알림 발송 (`complete` / `error` / `needs_input` / `custom`)
- **1 결과 → 1 답장** — 블로킹 MCP 툴 `ask` 가 알림을 보내고 사용자의 답장 1개를 기다렸다가 그 텍스트를 세션으로 돌려줌 → 작업이 이어짐
- **제로컨피그 탐색** — UDP 멀티캐스트로 PC 자동 발견 (+ 수동 IP / 최근 연결 히스토리)
- **무클라우드** — 데이터가 외부로 나가지 않음 (LAN 직결)
- **클라이언트 편의** — 별칭/#해시태그 기기명, 플로팅/최소화 컴팩트 뷰, 스와이프 삭제, Windows 토스트·트레이·로그인 시 자동시작, 인앱 연동 설치 버튼

---

## 아키텍처

```
Claude/Codex ──(Stop/Notification 훅 · Codex notify)──┐
   │ (세션마다) stdio MCP 서버 기동                      ▼
   └─────────────► PC Hub (순수 Dart, shelf HTTP+WS) ──WS──► Flutter 클라(PC/Android)
                   세션 레지스트리 · /notify 상관·중복제거 · reply 롱폴 · UDP 디스커버리
   notify : 단방향 알림      ask : 알림 후 답장 1개 대기→반환(세션 재개)
```

세 레퍼런스의 장점만 결합: **Happy**(세션/알림 모델) + **LocalSend**(LAN 디스커버리·UX·"PC가 곧 서버") + **Flutter**(단일 코드 Windows+Android) + **MCP/훅**(트리거).

> 훅은 턴 종료 후라 답장을 주입할 수 없으므로, "1 결과 → 1 답장"의 핵심은 블로킹 MCP 툴 `ask`. 훅은 답장이 필요 없는 완료 알림의 결정적 안전망.

---

## 저장소 구조

```
.
├─ packages/hub/      # 순수 Dart Hub (shelf HTTP+WS, 세션 레지스트리, reply 롱폴, UDP 디스커버리)
│                     #   standalone 실행: dart run bin/hub_server.dart
├─ mcp-server/        # TypeScript stdio MCP 서버 (tools: notify, ask) — 세션마다 기동
├─ app/              # Flutter 클라이언트 (Windows + Android + web), Hub를 데스크톱에 내장
├─ integrations/     # Claude Stop/Notification 훅 · 공용 poster · session-notify 스킬 · Codex notify/AGENTS
├─ installer/        # install.ps1 / uninstall.ps1 / firewall.ps1 (Claude·Codex 연동 자동 설치)
├─ tools/            # ws-tail / reply / integration-test / mcp-smoke (개발 하네스)
└─ docs/PROTOCOL.md  # 와이어 프로토콜 단일 진실원 (cln/1)
```

---

## 빠른 시작

### 1) PC (Windows)
1. 릴리스 zip 압축 해제 → `LocalNotification.exe` 실행 (첫 실행 시 방화벽 "개인 네트워크" 허용)
2. 앱의 **"Set up Claude / Codex integration"** 버튼 클릭 → MCP+훅+스킬 자동 등록 *(전제: Node.js, PowerShell 7)*
   - 수동: `pwsh installer/install.ps1 -DryRun` → `pwsh installer/install.ps1 -Firewall`
3. Claude/Codex 세션 재시작

### 2) Android
1. `LocalNotification.apk` 설치(출처 불명 허용) → 알림 권한 허용
2. 같은 Wi-Fi에서 PC의 `IP:53319` 입력해 연결 (마지막 IP 자동복원 / 히스토리 드롭다운)

> ⚠️ 사내·게스트 Wi-Fi는 **클라이언트 격리(기기간 차단)** 가 흔해 연결이 막힐 수 있습니다. 가정용 Wi-Fi/핫스팟으로 먼저 검증하세요.

---

## 소스에서 빌드

전제: **Flutter SDK**, **Node.js 18+**. (Windows 데스크톱 빌드는 Visual Studio "Desktop development with C++", Android는 SDK 36 필요)

```bash
# Hub (순수 Dart — VS C++ 불필요)
cd packages/hub && dart pub get && dart analyze && dart test

# MCP 서버
npm --prefix mcp-server ci && npm --prefix mcp-server run build

# Flutter 앱
cd app && flutter pub get && flutter analyze && flutter test
flutter build windows --release      # 또는
flutter build apk --release

# 종단 검증 (Hub 실행 후)
dart run packages/hub/bin/hub_server.dart   # 별도 터미널
node tools/integration-test.js
node tools/mcp-smoke.js
```

---

## 포트 · 식별 · 보안

- **포트**: 디스커버리 UDP `224.0.0.167:53318` · Hub HTTP/WS `53319` (점유 시 53319–53329 폴백)
- **식별/영속**: `~/.cln/hub.json` 에 token·fingerprint·alias 저장 (재시작 유지)
- **보안(MVP)**: 같은 LAN을 신뢰해 원격 토큰을 기본 미요구. 답장은 LLM 세션에 프롬프트로 주입되므로 **신뢰 LAN에서만** 사용 권장. 강제하려면 Hub를 `CLN_REQUIRE_TOKEN=1` 로 실행.

자세한 와이어 규격은 [`docs/PROTOCOL.md`](docs/PROTOCOL.md).

---

## CI

GitHub Actions 워크플로우 [`​.github/workflows/ci.yml`](.github/workflows/ci.yml):

| Job | 내용 |
|---|---|
| `hub` | Dart: `pub get` · `analyze` · `test` |
| `mcp-server` | Node: `npm ci` · `npm run build` |
| `app` | Flutter: `pub get` · `analyze` · `test` |
| `build-apk` / `build-windows` | 릴리스 아티팩트 생성 (push/dispatch) |

---

## 로드맵

- Android 백그라운드 상시 수신 (Foreground Service) + 멀티캐스트 락(폰 자동탐색)
- 디바이스별 토큰 + PIN/QR 페어링
- APK 정식 서명 / 멀티 PC 동시 구독
- (옵션) Hub 정적 웹 서빙 — 무설치 "보기/답장" 대시보드 *(브라우저 OS 알림은 http LAN 제약으로 불가)*

---

## License

[MIT](LICENSE) © 2026 ashuatz (정지상). 의존성 라이선스는 각 패키지 참조.
