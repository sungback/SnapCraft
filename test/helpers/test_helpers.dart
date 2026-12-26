import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:screen_capturer/screen_capturer.dart';

/// 테스트용 임시 디렉터리 경로를 반환하는 `PathProviderPlatform` 목.
class FakePathProvider extends PathProviderPlatform {
  FakePathProvider(this.tempPath);

  final String tempPath;

  @override
  Future<String?> getTemporaryPath() async => tempPath;
}

/// 지정된 액션 또는 고정 바이트로 캡처 파일을 작성하는 `SystemScreenCapturer` 목.
class FakeSystemScreenCapturer with SystemScreenCapturer {
  FakeSystemScreenCapturer(this.action);

  FakeSystemScreenCapturer.fromBytes(Uint8List bytes)
    : action = ((path) => File(path).writeAsBytes(bytes));

  final Future<void> Function(String path) action;

  @override
  Future<void> capture({
    required CaptureMode mode,
    String? imagePath,
    bool copyToClipboard = true,
    bool silent = true,
  }) => action(imagePath!);
}

/// `FakeSystemScreenCapturer`를 주입하기 위한 `ScreenCapturerPlatform` 목.
class FakeCapturePlatform extends ScreenCapturerPlatform {
  FakeCapturePlatform(this.systemScreenCapturer);

  @override
  final SystemScreenCapturer systemScreenCapturer;
}

/// 테스트용 단색 `ui.Image`를 생성합니다. 호출자가 `dispose()`를 책임집니다.
Future<ui.Image> createSolidImage({
  int width = 100,
  int height = 100,
  Color color = const Color(0xFFFFFFFF),
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

/// 테스트용 단색 PNG 바이트 배열을 생성합니다.
Future<Uint8List> createSolidPngBytes({
  int width = 100,
  int height = 100,
  Color color = const Color(0xFFFFFFFF),
}) async {
  final image = await createSolidImage(
    width: width,
    height: height,
    color: color,
  );
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('테스트 PNG 인코딩 실패');
    }
    return byteData.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}
