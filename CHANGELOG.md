# Changelog

버전별 주요 변경 사항. 진행 중/예정 작업은 `TASKS.md`를 참조하세요.

## v1.0.50
- 업데이트 안전성 강화:
  - 다운로드/체크섬 요청과 리다이렉트(최대 5회) 대상에 HTTPS 및 GitHub 호스트(`github.com`, `api.github.com`, `*.githubusercontent.com`) 검증을 추가했습니다.
  - 다운로드·체크섬·설치 실패 시 생성한 `install_*` 임시 폴더를 즉시 정리하도록 개선했습니다.
- 보안 · 안정성 · 클립보드 개선:
  - `copyForAgent()`가 `copyToClipboard()`와 동일한 세대·쓰기 큐를 공유해 최신 복사 요청만 반영하고 이전 임시 파일을 정리합니다.
  - `HistoryStorageService`가 `index.json`의 `imageFile`/`thumbFile` 경로 순회 문자열을 거부합니다.
  - 캡처 및 자르기 ID·임시 파일명에 마이크로초(`microsecondsSinceEpoch`) 타임스탬프를 사용해 연속 작업 충돌을 방지합니다.
  - LRU 축출(민감 주석 항목 포함), 핀 고정 모드 안전성, OCR 임시 파일 정리, macOS OCR 로딩을 개선했습니다.
- 단축키 UX 개선:
  - 핀 고정 모드에서 `Cmd/Ctrl+O`·`Cmd/Ctrl+V`, 텍스트 편집 중 `Cmd/Ctrl+S` 오동작을 차단했습니다.
  - 카운트다운/핀/자르기 상태가 아닐 때 `ESC` 키로 선택된 주석을 해제하도록 개선했습니다.

## v1.0.49
- 히스토리 이미지와 인덱스 저장 실패를 사용자에게 알리고 민감 이미지 생성 실패 시 저장을 중단하도록 개선했습니다.
- 이미지 가져오기 완료 처리, 캔버스 자르기 시작 처리와 단축키 바인딩을 정리하고 저장 실패 및 재시도 테스트를 추가했습니다.

## v1.0.48
- CI 품질 게이트 및 정적 분석 엄격화:
  - GitHub Actions `quality` 잡 추가: 포맷 검사, `flutter analyze`, 미사용 의존성·고립 파일 검사(`tool/check_quality.dart`), 중복 코드 검사(`jscpd`), 테스트 커버리지 요약(`publish-release` 차단 조건 연동)
  - `analysis_options.yaml`에 `strict-casts`, `strict-raw-types`, `unawaited_futures` 등 규칙 강화 및 전체 Dart 코드 포맷·린트 일괄 정리(`TrayService.handleMenuAction` `await` 처리 포함)

## v1.0.47
- 죽은 코드 정리 및 중복 제거 리팩터링:
  - 미사용 코드·의존성(`cupertino_icons`, `openMacScreenRecordingSettings`, `containsId`, `isOcrRunning`, `TrayService._initialized`, `annotationStrokeWidths`, `UpdateService.isNewerVersion`) 제거 및 테스트 전용 API(`@visibleForTesting`) 명시
  - 핵심 로직 중복 통합: `ExportService` 원본 읽기/이미지 확보, `HistoryStore` 영속화 파이프라인, `WorkspaceController` 주석 영속화 동기화·Undo/Redo, `AnnotationCanvas` 인터랙션 상태 초기화, `ShortcutSettingsDialog`/`ToolbarActionRow` 공용 UI 헬퍼
  - 하드코딩 색상 61건을 `AppColors` 토큰(`divider`, `panel`, `accentLight` 추가)으로 통합 및 채널·임시 디렉터리명 상수화
  - 공용 테스트 헬퍼(`test/helpers/test_helpers.dart`) 도입으로 중복 테스트 더블·단색 이미지 생성 로직 통합

## v1.0.46
- 안정성 · 데이터 정합성 · 핀 모드 UX 수정:
  - Windows 네이티브 WinRT OCR 백그라운드 스레드 종료 시 Use-After-Free 크래시 방지(`MethodResult` UI 스레드 소유권 분리 및 `OnDestroy()` 정리)
  - 캡처 삭제·크롭과 히스토리 디스크 영속화 간 레이스 컨디션 해소(항목별 쓰기/삭제 직렬화 및 세대/소속 검증)
  - LRU 축출 항목의 지연 로딩 중 핀 고정(`Always-on-Top`) 전환 시 레이아웃 깨짐 방지

## v1.0.45
- 히스토리 영속화 · 업데이트 안정성 강화:
  - 인앱 업데이트 설치 후 `exit(0)` 직전에 대기 중인 히스토리 영속화 플러시 및 트레이 정리를 수행하는 `onBeforeExit` 훅 추가
  - 에셋 저장 성공 항목만 `index.json`에 기록해 댕글링 참조를 방지하고, LRU 축출에서 동기 `existsSync()` 제거 및 미영속 항목의 256MB 방어선 복구
- 보안 가림 · 블러 디스크 원본 잔존 방지:
  - 보안 가림(`redaction`)·블러(`blur`) 추가/수정/삭제/Undo/Redo 시 디스크 `images/`·`thumbs/`를 병합(또는 복원)된 PNG로 원자적 덮어쓰기하고 `index.json`에서 민감 주석 제외(세션 내 Undo/Redo는 유지)
- 캡처 · 핀 모드 UX 및 Windows OCR · 구조 개선:
  - 캡처 직후 자동 복사에 `1x 축소`/`배경 꾸미기` 옵션을 반영하고, 핀 고정 모드(`PinnedCaptureView`)에서도 복사/실행 취소/줌/도구 단축키 및 `ESC` 해제 지원
  - Windows 네이티브 WinRT OCR 채널(`snap_craft/ocr`) 추가(미구현 시 PowerShell 폴백 유지)
  - `WorkspaceController`에서 `HistoryStore`·`ExportCoordinator`를 분리해 책임 경계 개선 및 패치 의존성 업그레이드

## v1.0.44
- 캡처 히스토리 · 마크업 영속화 (`HistoryStorageService`):
  - 최근 캡처 원본 PNG, 360px 경량 썸네일, 마크업(주석) 메타데이터(`index.json`)를 `Application Support/history`에 원자적으로 저장하여 앱 재시작 및 인앱 업데이트 후에도 작업 내역을 그대로 복원
  - 앱 종료·트레이 종료 전 대기 중인 저장 작업 플러시 및 시작 시 미참조 고아 파일 자동 정리 지원
- 온디맨드(지연) 이미지 로딩 & LRU 메모리 관리:
  - 사이드바는 경량 썸네일만 유지하고 풀해상도 `ui.Image`는 최근 접근 3개(LRU)만 메모리에 보관하며, 축출된 항목 선택 시 디스크에서 즉시 지연 디코딩해 4K/5K Retina 환경에서도 20개 히스토리를 안정적으로 유지

## v1.0.43
- 편집 · 마크업 UX 강화:
  - 타원(`ellipse`) 마크업 도구 추가 및 `Shift` 드래그 스냅(정사각형/정원/화살표 45° 단위) 지원
  - 선택한 사각형·타원·블러·보안 가림 모서리 리사이즈 및 화살표 양 끝점 조절 지원
  - 선택한 주석의 색상·굵기 실시간 변경(Undo/Redo 지원) 및 텍스트 주석 더블클릭 재편집 지원
  - 자르기(Crop) 영역 모서리·변 핸들 미세 조정 및 영역 내부 드래그 이동 지원
  - 마크업 도구 단일 키 단축키(`V/P/H/R/O/A/T/N/M/B/C`) 및 줌 단축키(`Cmd/Ctrl + +/-/0`) 추가
- 캡처 · AI 에이전트 · 내보내기 · 핀 고정 개선:
  - 지연 캡처 타이머(`0s / 3s / 5s`) 및 카운트다운 중 `ESC` 취소 지원
  - 에이전트 프롬프트 템플릿 커스터마이징(추가·수정·삭제·초기화, `SharedPreferences` 저장) 지원
  - 내보내기 옵션 추가: Retina 1x(50%) 축소 및 배경 패딩·그림자·둥근 모서리 꾸미기
  - 핀 고정(Always-on-Top) 상단 바 투명도 조절 슬라이더 및 빠른 클립보드 복사 버튼 추가
  - 최근 캡처 사이드바 접기/펼치기 및 썸네일 `RepaintBoundary` 최적화, UI `캡처` 표기 통일

## v1.0.42
- 안정성·보안·플랫폼 호환성 일괄 개선:
  - Windows OCR 경로 역슬래시 정규화, 환경변수 전달(스마트 따옴표/인젝션 방지) 및 타임아웃 적용, 스냅샷 기반 OCR 경쟁 조건 해소
  - 자동 업데이트 보안·안정성 강화: 외부 URL 스킴 검증 및 `rundll32` 실행 전환, Windows Zip Slip 검증 및 설치 폴더 화이트리스트 보완, HTTP 응답 타임아웃 추가, macOS 백업 번들 중복 인덱싱 방지 및 키체인 재서명 폴백
  - 창 닫기 트레이 숨김(`setPreventClose(true)`), 핀 모드 최소 창 크기 전환, 종료 시 트레이 아이콘 정리, 단축키 부분 등록 실패 격리·롤백 적용
  - 캔버스·위젯 버그 수정: 크롭 1px 반올림·재진입·도구 전환 처리, 선택 클릭 시 불필요한 Undo 스냅샷 방지, 스텝 카운터 최대값+1 부여, 한글 텍스트 `hitTest` 보정, `TextPainter` 리소스 해제, 다이얼로그 생명주기(`PopScope`, `TextEditingController`, `mounted` 체크) 보강
  - macOS Vision OCR `FlutterResult` 이중 호출 방지 및 Finder 파일 경로 해석 개선, Windows 창 선택기 재진입·GDI/클립보드 재시도·`WM_FONTCHANGE` 널 체크 보강

## v1.0.41
- `CaptureCanvasPainter.shouldRepaint`를 상태 비교 기반으로 최적화해 불필요한 전체 캔버스 리페인트 제거
- '캡쳐 시 앱 창 자동 숨김' 설정을 `SharedPreferences`에 영속화하여 앱 재시작 후에도 유지되도록 개선

## v1.0.40
- 단축키 설정 다이얼로그에서 새 단축키 녹화 중 기존 글로벌 단축키를 일시 해제(`suspend`)하고, 취소·적용·기본값 복원·창 닫기 시 재등록(`resume`)하여 기존 단축키 충돌 방지

## v1.0.39
- macOS 인앱 업데이트 재서명(`resignMacBundleForTcc`)에서 `--deep`과 `--options runtime`을 제거하고 `Contents/Frameworks/*`를 개별 서명한 뒤 앱 본체를 서명하도록 CI 서명 정책과 일치화

## v1.0.38
- 클립보드/에이전트 이미지 복사 시 직전 임시 PNG 파일을 즉시 정리하고, 캡처 항목 삭제 시 연결된 임시 클립보드 파일도 함께 삭제하도록 개선하여 보안 가림·블러 전 원본 잔존 방지

## v1.0.37
- 상단 툴바 반응형 레이아웃 적용: 좁은 창(`< 1340px`)에서는 마크업 도구를 아이콘 전용(+툴팁)으로 전환해 최소 창 폭(`880px`)에서도 실행 취소/지우기까지 한 줄에 표시하고, `< 1220px`에서는 캡처 단축키 배지를 툴팁으로 이동해 `PNG 저장` 버튼이 1행에 유지되도록 개선

## v1.0.36
- `[보안 가림]` 옆에 `[블러]` 마크업 도구 추가 (드래그 영역 블러 렌더링, 선 굵기 프리셋으로 강도 조절, 완료 시 클립보드 자동 복사 지원)

## v1.0.35
- 앱 진입점, 컨트롤러, 모델, 서비스, 위젯 및 macOS/Windows 네이티브 핵심 소스 코드 전반에 이해하기 쉬운 한국어 주석 보강

## v1.0.34
- 마크업 스텝 카운터·텍스트 치수 계산을 `AnnotationItem` 단일 소스로 통합하고, `CaptureFiles.cleanStale`의 임시 파일 정리 패턴 보강 및 중복 정리 로직 제거
- `main.dart`에서 업데이트 스케줄러(`UpdateCoordinator`), 핀 고정 뷰(`PinnedCaptureView`), 하단 상태바(`BottomStatusBar`)를 분리하고 `CaptureItem`에 히스토리 스냅샷 메서드를 캡슐화
- `AnnotationCanvas`의 줌/팬 좌표 변환(`CanvasViewportTransform`)과 텍스트 입력 다이얼로그를 분리하고 공용 다크 테마 색상(`AppColors`) 적용
- `UpdateReleaseParser`로 릴리즈 JSON/버전/체크섬 파싱을 분리하고 캡처 디렉터리·이미지 디코딩 헬퍼 공용화

## v1.0.33
- 마크업 편집 이력(Undo/Redo)을 스냅샷 스택 구조(`AnnotationHistoryEntry`)로 전환하여 주석 추가뿐 아니라 이동·삭제·전체 초기화까지 일관되게 실행 취소/다시 실행 지원
- 툴바의 전체 지우기 버튼 활성화 상태(`canClear`)를 실행 취소(`canUndo`)와 분리하고 단위/위젯 테스트 보강

## v1.0.32
- 자동 업데이트 검증용 릴리스(초기 상태바 문구 맞춤법 다듬기: `캡쳐하세요` → `캡처하세요`)

## v1.0.31
- 백그라운드 주기적 업데이트 확인(1시간 간격) 및 트레이 복원 시 쿨다운(15분) 기반 자동 재확인 추가
- 업데이트 다이얼로그를 열 때 미감지 상태인 경우 자동으로 최신 버전을 재조회하도록 개선 (동일 버전 중복 스낵바 알림 방지)

## v1.0.30
- `AnnotationCanvas`에서 `CaptureCanvasPainter`(`canvas_painter.dart`) 및 줌/크롭 오버레이(`canvas_overlays.dart`) 분리
- `ExportService`에서 순수 렌더링 로직을 `SceneRenderer` (`scene_renderer.dart`)로 분리
- `TopToolbar`를 `ToolbarActionRow` (`toolbar_action_row.dart`)와 `ToolbarMarkupRow` (`toolbar_markup_row.dart`)로 분리
- Windows 네이티브 `flutter_window.cpp`에서 창 캡쳐(`window_capture.{h,cpp}`) 및 멀티 포맷 클립보드(`clipboard_helper.{h,cpp}`) 모듈 분리

## v1.0.29
- Windows 자동 업데이트를 `robocopy /MIR` 기반 증분 미러링으로 개선(구버전 잔여 파일 정리, 롤백 시에만 `/IS /IT` 강제 덮어쓰기)
- 업데이트 성공 후 압축 해제 폴더 즉시 정리 및 앱 시작 시 임시 업데이트 폴더(`snap_craft_update/install_*`) 자동 정리 추가

## v1.0.28
- `lib/main.dart`의 워크스페이스 상태·비즈니스 로직을 `WorkspaceController` (`lib/controllers/workspace_controller.dart`)로 분리하여 유지보수성 및 단위 테스트 가능성 개선
- `pubspec.yaml` 패키지 설명 및 `README.md` 기능·구조 문서 최신화

## v1.0.27
- Windows 로컬 OCR 지원 추가: Windows 10/11 내장 WinRT `Windows.Media.Ocr` 엔진 연동 (`OcrService`)
- Windows 멀티 포맷 클립보드 채널(`snap_craft/clipboard`) 구현: `PNG`, `CF_DIB`, `CF_HDROP`, `CF_UNICODETEXT` 동시 기록으로 GUI 앱 이미지 붙여넣기와 터미널 AI 에이전트 파일 경로 붙여넣기 모두 지원

## v1.0.26
- 캔버스 확대/축소(줌 컨트롤 및 `Cmd/Ctrl + 휠`), 줌 상태 팬 이동, 개별 주석 선택(`선택` 도구)·드래그 이동·`Delete` 삭제 기능 추가
- OS 로그인 시 자동 실행(`--start-minimized` 트레이 조용한 시작) 옵션 추가 (`StartupService`)
- 클립보드 이미지 붙여넣기(`Cmd/Ctrl + V`) 및 외부 이미지 파일 열기(`Cmd/Ctrl + O`) 기능 추가

## v1.0.25
- 시스템 트레이 메뉴의 캡쳐 단축키 라벨이 하드코딩(`Cmd+Shift+1/2/3`)되던 문제를 수정하고 `HotkeyService`의 실제 단축키와 동기화
- `tray_manager` deprecated `legacy.dart` 의존을 최신 `TrayIcon`/`Menu` 네이티브 API로 마이그레이션
- `TASKS.md` 및 `README.md` 프로젝트 구조 문서를 최신 코드베이스 기준으로 정리

## v1.0.24
- 캡쳐 직후 지정 폴더에 자동 저장(Auto-Save on Capture) 옵션 추가 (`PNG 저장 옵션` 메뉴 토글 및 폴더 미지정 시 선택 창 연동)
- 자동 저장 실패 시에도 캡쳐 항목을 유지하고 상태바에 결과를 안내하도록 처리

## v1.0.23
- macOS 자동 업데이트 팀 서명 검증 오류 수정: 정식 개발자 서명 앱과 SHA256 검증된 임시 서명(Ad-hoc) 배포본 간 업데이트 호환성 개선

## v1.0.22
- 시스템 트레이(macOS 메뉴바 / Windows 트레이) 상주 모드 추가: 창 닫기 시 백그라운드 유지 및 빠른 메뉴(캡쳐 모드별 실행, 창 열기, 종료) 지원
- 단축키 및 시스템 설정 다이얼로그에 '창 닫기 시 시스템 트레이로 숨기기' 옵션 추가
- macOS 자동 업데이트 무결성 검증 완화: SHA256 체크섬 확인 시 임시 서명(Ad-hoc) 환경에서도 인앱 자동 업데이트 허용

## v1.0.21
- macOS Vision 프레임워크 기반 화면 텍스트 추출(OCR) 및 복사/편집 다이얼로그 추가
- Ghostty / agy / Claude Code 등 터미널 및 AI 에이전트 연동용 프롬프트 템플릿 복사 기능 추가
- 캡쳐 이미지를 화면 최상단에 띄워 레퍼런스로 활용하는 핀 고정(Always-on-Top) 플로팅 모드 추가

## v1.0.20
- 스텝 카운터(Step Counter) 마크업 도구 추가: 클릭할 때마다 순차적 번호(①, ②, ③) 스탬프 삽입
- 캡쳐 이미지 자르기(Crop) 도구 추가: 영역 지정 및 단축키(Enter/ESC) 지원, 기존 마크업 반영 리사이즈

## v1.0.19
- Windows 영역 캡쳐 결과 전달 대기 개선

## v1.0.18
- 업데이트 안내 문구 변경

## v1.0.17
- Windows 업데이트 설치기 시작 확인 및 설치 실패 진단 개선

## v1.0.16
- 업데이트 안내 문구를 간결하게 수정

## v1.0.15
- Windows 자동 업데이트에서 설치 폴더 이동 대신 백업과 파일 복사를 사용하고 잠긴 파일을 재시도하도록 개선

## v1.0.14
- 업데이트 설치 로직을 macOS/Windows 설치기 파일로 분리(동작 변경 없음)
- 단축키 등록 실패를 설정 창에 표시, 릴리즈 페이지 열기 실패를 오류로 알림, 앱 버전을 알 수 없을 때 업데이트 알림이 잘못 뜨지 않도록 수정

## v1.0.13
- 자동 업데이트 설치 전 무결성 검증 추가: 릴리즈의 SHA256SUMS.txt와 내려받은 파일의 SHA256을 비교하고, macOS는 새 앱의 서명 팀이 현재 앱과 같은지 확인

## v1.0.12
- 모자이크를 불투명 검정색 보안 가림으로 대체하고, 가림 완료 시 편집 이미지를 자동으로 클립보드에 복사
- 연속 복사의 최신 결과 우선 처리, 대기 요청 취소 및 복사 실패 후 재시도와 픽셀 차폐 회귀 테스트 추가

## v1.0.11
- macOS Ad-hoc 서명에 identifier 기반 designated requirement 적용: 업데이트마다 화면 기록 권한 팝업이 반복되던 문제 수정

## v1.0.10
- v1.0.9 macOS 빌드가 실행 직후 종료(HotKey.framework 라이브러리 검증 실패)되는 문제 수정: Ad-hoc 서명에서 hardened runtime 제거

## v1.0.9
- macOS 배포를 인증서·Secrets 없는 Ad-hoc 서명으로 전환하고, 인앱 업데이트는 서명 구조만 검증 (개발자 인증서가 있는 Mac은 설치 전 재서명 유지)

## v1.0.8
- PNG 일회성 저장과 저장 실패 복구 검증을 보강하고 테스트의 비동기 대기 안정성 개선

## v1.0.7
- PNG 저장 폴더 지정·변경·해제 및 재시작 후 설정 유지, 다른 위치에 일회성 저장 지원
- 직접 저장 시 파일명 충돌·중복 실행 방지, 사용할 수 없는 저장 폴더 변경 경로 개선

## v1.0.6
- 캡쳐 오류 후 재시도 및 업데이트 백업·실패 복원 지원, macOS 배포 서명 검증 강화
- 이미지·임시 파일 수명 관리 및 최근 캡쳐 보관 한도 적용, Windows 경로 비교·단축키 표시 수정

## v1.0.5
- SnapCraft 전용 앱 아이콘 적용 (macOS `AppIcon.appiconset` 전 해상도, Windows `app_icon.ico` 멀티 해상도)

## v1.0.4
- Windows 창 캡쳐 시 가려진 영역/테두리 여백이 찍히는 문제 해결 (네이티브 Win32 창 선택기, 자동 전면화, `DWMWA_EXTENDED_FRAME_BOUNDS` 크롭)

## v1.0.3
- macOS 인앱 업데이트 후 화면 기록 권한(TCC) 팝업이 재발하는 문제 해결 (`UpdateService._resignMacBundleForTcc` 재서명)

## v1.0.2
- `UpdateDialog` 하단 버튼 레이아웃 오버플로우 수정
- GitHub Actions 빌드 속도 최적화 (macOS arm64 전용, CocoaPods 캐싱, 병렬 패키징, Windows `7z` 멀티스레드 압축)

## v1.0.1
- Windows 타이틀바 최소화/최대화 버튼 누락 수정

## 초기 구현 (v1.0.1 이전)
- 3가지 캡쳐 모드(영역/전체/창), 캡쳐 시 앱 창 자동 숨김·복원
- 글로벌 단축키 및 변경 다이얼로그
- 6종 마크업 도구(펜, 형광펜, 사각형, 화살표, 텍스트, 모자이크), 8색 팔레트, 3단계 굵기, Undo/Redo/전체 지우기
- 최근 캡쳐 히스토리 사이드바
- macOS 안정화: 창 숨김 시 종료 방지, FilePicker 권한, Developer ID 서명, 멀티 포맷 클립보드 채널
- 배포: GitHub Actions 빌드, `pubspec.yaml` 버전 상승 시 자동 Release 생성, 인앱 자동 업데이트
