import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_craft/services/ocr_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Windows OCR parity', () {
    test('buildWindowsOcrScript가 환경변수 경로와 타임아웃을 사용해 WinRT OCR을 호출한다', () {
      final script = OcrService.buildWindowsOcrScript();

      expect(script, contains(r'$env:SNAPCRAFT_OCR_IMAGE_PATH'));
      expect(script, contains(r'GetFileFromPathAsync($imagePath)'));
      expect(script, contains(r'$netTask.Wait(30000)'));
      expect(script, contains('Windows.Media.Ocr.OcrEngine'));
      expect(script, contains('TryCreateFromUserProfileLanguages'));
      expect(script, contains('[System.Text.Encoding]::UTF8'));
    });

    test('normalizeWindowsPath가 슬래시를 역슬래시로 정규화한다', () {
      expect(
        OcrService.normalizeWindowsPath(
          r"C:\Users\O’Brien\AppData\Local\Temp/snap_craft/shot'1.png",
        ),
        r"C:\Users\O’Brien\AppData\Local\Temp\snap_craft\shot'1.png",
      );
    });

    test(
      'extractWindowsTextWithRunner가 환경변수 전달·정상 출력 트림·실패 오류를 처리한다',
      () async {
        String? passedEnvPath;
        final ok = await OcrService.instance.extractWindowsTextWithRunner(
          'C:\\temp/shot\u20191.png',
          (executable, arguments, {environment}) async {
            expect(executable, 'powershell.exe');
            expect(arguments, contains('-Command'));
            passedEnvPath = environment?['SNAPCRAFT_OCR_IMAGE_PATH'];
            return ProcessResult(
              0,
              0,
              '  Hello Windows OCR\r\nLine 2  \r\n',
              '',
            );
          },
        );
        expect(passedEnvPath, 'C:\\temp\\shot\u20191.png');
        expect(ok, 'Hello Windows OCR\r\nLine 2');

        expect(
          () => OcrService.instance.extractWindowsTextWithRunner(
            r'C:\temp\shot.png',
            (executable, arguments, {environment}) async =>
                ProcessResult(0, 1, '', 'No OCR language pack'),
          ),
          throwsA(isA<StateError>()),
        );
      },
    );

    test('extractWindowsTextWithChannelOrFallback이 네이티브 채널을 우선 호출한다', () async {
      const channel = MethodChannel('snap_craft/ocr');
      String? receivedPath;
      var processCalled = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'recognizeText');
            receivedPath = (call.arguments as Map)['path'] as String?;
            return '  Native WinRT OCR  ';
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final text = await OcrService.instance
          .extractWindowsTextWithChannelOrFallback(
            'C:/temp/native.png',
            runProcess: (executable, arguments, {environment}) async {
              processCalled = true;
              return ProcessResult(0, 0, 'fallback', '');
            },
          );

      expect(receivedPath, r'C:\temp\native.png');
      expect(text, 'Native WinRT OCR');
      expect(processCalled, isFalse);
    });

    test('extractWindowsTextWithChannelOrFallback이 MissingPluginException 시 PowerShell로 폴백한다', () async {
      const channel = MethodChannel('snap_craft/ocr');
      var processCalled = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);

      final text = await OcrService.instance
          .extractWindowsTextWithChannelOrFallback(
            'C:/temp/fallback.png',
            runProcess: (executable, arguments, {environment}) async {
              processCalled = true;
              expect(executable, 'powershell.exe');
              expect(
                environment?['SNAPCRAFT_OCR_IMAGE_PATH'],
                r'C:\temp\fallback.png',
              );
              return ProcessResult(0, 0, 'Fallback OCR', '');
            },
          );

      expect(processCalled, isTrue);
      expect(text, 'Fallback OCR');
    });

    test('Windows 러너 소스에 네이티브 WinRT OCR 채널과 runtimeobject.lib가 연결되어 있다', () {
      final cmake = File('windows/runner/CMakeLists.txt').readAsStringSync();
      final flutterWindow = File('windows/runner/flutter_window.cpp')
          .readAsStringSync();
      final ocrHelper = File('windows/runner/ocr_helper.cpp')
          .readAsStringSync();

      expect(cmake, contains('"ocr_helper.cpp"'));
      expect(cmake, contains('"runtimeobject.lib"'));
      expect(flutterWindow, contains('"snap_craft/ocr"'));
      expect(flutterWindow, contains('RecognizeTextFromImagePath'));
      expect(ocrHelper, contains('TryCreateFromUserProfileLanguages'));
    });
  });
}
