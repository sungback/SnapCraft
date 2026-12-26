import 'package:flutter/services.dart';
import 'package:screen_capturer/screen_capturer.dart';

const MethodChannel windowsCaptureChannel = MethodChannel(
  'snap_craft/windows_capture',
);

/// Windows 기본 영역 캡처 UI(`ms-screenclip`)를 띄우고, 선택이 끝난 뒤 클립보드 이미지를 PNG 파일로 저장합니다.
/// 피커가 느리게 뜨는 환경에서도 최대 10초(실행 감지 후 2초)까지 폴링하며 결과를 기다립니다.
Future<void> captureWindowsRegion(String imagePath) async {
  await Clipboard.setData(const ClipboardData(text: ''));
  await windowsCaptureChannel.invokeMethod<void>('startRegionCapture');
  var seenPicker = false;
  var absentSince = DateTime.now();
  final deadline = DateTime.now().add(const Duration(minutes: 2));
  while (DateTime.now().isBefore(deadline)) {
    final state = await windowsCaptureChannel.invokeMapMethod<String, bool>(
      'regionCaptureState',
    );
    if (state?['image'] == true) {
      await ScreenCapturerPlatform.instance.saveClipboardImageAsPngFile(
        imagePath: imagePath,
      );
      return;
    }
    if (state?['active'] == true) {
      seenPicker = true;
      absentSince = DateTime.now();
    } else if (DateTime.now().difference(absentSince) >
        Duration(seconds: seenPicker ? 2 : 10)) {
      if (!seenPicker) {
        throw StateError('Windows 영역 캡처 화면을 시작하지 못했습니다.');
      }
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Windows 영역 캡처가 시간 초과되었습니다.');
}
