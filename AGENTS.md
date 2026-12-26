# AGENTS.md — SnapCraft 프로젝트 에이전트 가이드

수동적 지시 대행자가 아니라 책임 있는 시니어 엔지니어로서 주도적으로 문제를 진단하고 최선의 대안을 제안·실행하세요. 단, 실기기 검증이 필요한 사항·파괴적 변경·제품/배포 정책 결정은 추측하지 말고 근거와 선택지를 제시해 확인하세요.

이 문서는 AI 코딩 에이전트(Claude Code, Codex, Antigravity 등)가 **SnapCraft** 프로젝트를 이해하고 수정·빌드·배포할 때 반드시 준수해야 할 아키텍처 규칙과 플랫폼별 주의사항을 정의합니다.

---

## 1. 프로젝트 개요

* **프로젝트명**: SnapCraft (`snap_craft`, Bundle ID: `com.example.snapCraft`)
* **목적**: macOS 및 Windows를 지원하는 크로스플랫폼 화면 캡처 및 마크업(주석) 편집 데스크톱 앱
* **프레임워크**: Flutter Desktop (Dart 3.x / Flutter 3.47+)
* **패키지/버전**: `pubspec.yaml` 참조. 클립보드 이미지·파일 경로 복사는 `pasteboard`와 네이티브 채널(`snap_craft/clipboard`)을 함께 사용합니다.

---

## 2. 디렉터리 및 코드 아키텍처

구조는 `lib/{controllers,models,services,theme,widgets}`와 `lib/main.dart`를 직접 확인하세요. 코드만으로 드러나지 않는 불변 조건만 적습니다.

* **좌표계**: `AnnotationItem.points`는 화면 위젯 크기가 아닌 **원본 이미지 픽셀 좌표(`0..width`, `0..height`)**로 저장합니다. `lib/widgets/annotation_canvas.dart`가 `CanvasViewportTransform`을 통해 화면 좌표를 변환합니다.
* **렌더링 공용화**: `lib/services/scene_renderer.dart`의 `SceneRenderer.paintCaptureScene()`이 단일 소스이며(`export_service.dart`에서 위임·재노출), 실시간 캔버스와 PNG 내보내기·자르기·OCR 스냅샷이 공유합니다. 렌더링을 바꾸면 모든 경로에 반영됩니다.
* **보안 가림(`redaction`)·블러(`blur`) 영속화 불변 조건**: 민감 주석을 추가/수정/삭제/Undo/Redo할 때는 `HistoryStore.syncSensitiveItemPersistence()`로 병합(또는 복원)된 PNG를 디스크 `images/`·`thumbs/`에 원자적으로 덮어쓰고 `index.json`에서 민감 주석을 제외합니다. 항목별 쓰기와 삭제는 반드시 `HistoryStorageService._itemWriteChains`로 직렬화하고, 비동기 저장 전후에 세대(`_itemAssetGeneration`)와 히스토리 소속 여부를 확인해 삭제된 파일이 다시 기록되지 않게 합니다.
* **LRU 메모리 관리 및 이미지 해제**: 풀해상도 `ui.Image`는 `HistoryStore.maxDecodedInMemory`(3개)까지만 메모리에 유지하고 초과 항목은 디스크에서 지연 디코딩합니다. 사이드바는 경량 썸네일(최대 360px)만 사용하며, 사용 중인 `ui.Image`는 프레임 충돌 방지를 위해 `addPostFrameCallback`으로 해제합니다.
* **종료 전 영속화 플러시**: 창 닫기, 트레이 종료, 인앱 업데이트 재시작 등 어떤 경로에서든 `exit(0)` 호출 전에 반드시 `flushPersistence()`와 `TrayService.dispose()`를 실행합니다.
* **자동 업데이트**: `lib/services/update_service.dart`가 GitHub Releases(`sungback/SnapCraft`)를 조회하고 `SHA256SUMS.txt` 무결성을 검증한 뒤 플랫폼별 설치기에 위임합니다.
  * macOS: `lib/services/update_installer_macos.dart` (`MacUpdateInstaller.resignMacBundleForTcc`) — `.app` 교체 전 조건에 따라 재서명(아래 3번 규칙).
  * Windows: `lib/services/update_installer_windows.dart` — 백업 후 `robocopy /MIR`로 파일을 교체(롤백 시 `/IS /IT` 강제 덮어쓰기).

---

## 3. 중요 플랫폼별 규칙 (절대 깨뜨리지 말 것)

1. **macOS 창 숨김 시 앱 종료 방지 (`macos/Runner/AppDelegate.swift`)**
   * `applicationShouldTerminateAfterLastWindowClosed`는 반드시 `false`를 반환해야 합니다. `true`로 변경하면 캡처 시 `windowManager.hide()`가 호출될 때 macOS가 앱을 강제 종료시킵니다.
   * 사용자가 창 닫기(`X`) 버튼을 눌렀을 때의 트레이 숨김/종료 처리는 `lib/main.dart`의 `WindowListener.onWindowClose()`에서 담당합니다.

2. **macOS 멀티 포맷 클립보드 채널 (`macos/Runner/MainFlutterWindow.swift`)**
   * `FlutterMethodChannel(name: "snap_craft/clipboard")`의 `copyImageAndFile` 메서드는 `NSPasteboardItem`에 `.png`, `.tiff`, `.fileURL`, `.string` 4가지 포맷을 동시에 기록합니다.
   * 이를 통해 GUI 앱/Claude Code에서는 **이미지**가 붙여넣어지고, Ghostty/`agy` 같은 터미널 에이전트에서는 **파일 경로**가 붙여넣어집니다.

3. **macOS 코드 서명 및 화면 기록 권한 (`TCC`) 유지**
   * **`--options runtime`과 `--deep`을 사용하지 마세요.** Hardened Runtime(`--options runtime`)은 `HotKey.framework` 라이브러리 검증 실패로 실행 직후 크래시를 일으키며, `--deep`은 중첩 코드 서명 검증 실패를 유발합니다.
   * 반드시 `Contents/Frameworks/*`를 먼저 개별 서명한 뒤 앱 본체를 서명해야 합니다(`.github/workflows/build.yml`, `lib/services/update_installer_macos.dart`와 동일 정책).
   * CI 배포본은 Ad-hoc 서명(`-`)에 **identifier 기반 designated requirement**를 지정해 업데이트 후에도 화면 기록 권한(TCC)이 유지되도록 합니다:

     ```bash
     APP_PATH="build/macos/Build/Products/Release/snap_craft.app"

     # 1) CI 기본 정책: Ad-hoc 서명 + identifier 기반 requirement (TCC 유지)
     for f in "$APP_PATH"/Contents/Frameworks/*; do
       codesign --force --sign - "$f"
     done
     codesign --force --entitlements macos/Runner/Release.entitlements \
       -r='designated => identifier "com.example.snapCraft"' --sign - "$APP_PATH"
     codesign --verify --deep --strict "$APP_PATH"

     # 2) 로컬 개발자 인증서 서명 시 (인증서 이름은 문서에 고정하지 않습니다)
     security find-identity -v -p codesigning
     CERT="Developer ID Application: <YOUR_NAME> (<TEAM_ID>)"
     for f in "$APP_PATH"/Contents/Frameworks/*; do
       codesign --force --sign "$CERT" "$f"
     done
     codesign --force --entitlements macos/Runner/Release.entitlements \
       --sign "$CERT" "$APP_PATH"
     codesign --verify --deep --strict "$APP_PATH"
     ```

   * Debug 빌드 서명 시에는 `macos/Runner/DebugProfile.entitlements`를 사용하세요.

4. **macOS 샌드박스 및 FilePicker Entitlements (`DebugProfile.entitlements`, `Release.entitlements`)**
   * `/usr/sbin/screencapture` 실행을 위해 `com.apple.security.app-sandbox`는 `<false/>`여야 합니다.
   * `file_picker`의 저장 다이얼로그(`NSSavePanel`) 동작을 위해 `com.apple.security.files.user-selected.read-write` `<true/>`와 `FilePicker.skipEntitlementsChecks()` 호출을 유지해야 합니다.

5. **Windows 네이티브 채널 3종 (`windows/runner/`)**
   * `snap_craft/clipboard` (`clipboard_helper.{h,cpp}`): `PNG`, `CF_DIB`, `CF_HDROP`, `CF_UNICODETEXT` 4가지 포맷을 동시에 기록합니다.
   * `snap_craft/windows_capture` (`window_capture.{h,cpp}`): `CaptureMode.window`는 기본 `ms-screenclip` 대신 네이티브 Win32 창 선택기(`DWMWA_EXTENDED_FRAME_BOUNDS` 크롭)를 사용합니다.
   * `snap_craft/ocr` (`ocr_helper.{h,cpp}`, `flutter_window.{h,cpp}`): 백그라운드 스레드에서 WinRT `Windows.Media.Ocr`을 실행하되, `flutter::MethodResult`는 반드시 UI 스레드(`FlutterWindow::pending_ocr_results_`)에서만 소유·해제합니다. `OnDestroy()`에서는 `flutter_controller_` 해제 전에 대기 중인 `MethodResult`와 채널을 먼저 정리해야 합니다(Use-After-Free 방지). 채널 미구현(`MissingPluginException`) 환경에서는 `OcrService`가 PowerShell 폴백을 유지합니다.

---

## 4. 개발 및 배포 워크플로우

* **정적 분석 및 테스트**: 코드 변경 후 항상 `flutter analyze`와 `flutter test`가 경고/오류 없이 통과하는지 확인합니다.
* **GitHub Actions 자동 릴리스 (주 배포 경로)**:
  * `pubspec.yaml`의 버전(`version: x.y.z+b`)을 올리고 `CHANGELOG.md`를 갱신한 뒤 `main` 브랜치에 푸시(또는 `v*` 태그 푸시)하면 `.github/workflows/build.yml`이 macOS(arm64)와 Windows(x64) 릴리스를 빌드하고 `SHA256SUMS.txt`를 포함한 GitHub Release를 자동 게시합니다.
* **로컬 배포 파일 (`dist/`)**:
  * 수동 패키징 산출물은 `dist/SnapCraft-macOS.dmg`, `dist/SnapCraft-macOS.zip`, `dist/SnapCraft-Windows-x64.zip`이며, `dist/` 폴더는 `.gitignore`에 의해 Git 커밋에서 제외됩니다.
* **작업 이력 관리**:
  * `TASKS.md`: 진행 중/예정 작업(Backlog)만 관리합니다. 작업을 끝내면 해당 항목을 삭제합니다.
  * `CHANGELOG.md`: 릴리스(`pubspec.yaml` 버전 상승)마다 버전별 변경 사항을 간결하게 추가합니다.
