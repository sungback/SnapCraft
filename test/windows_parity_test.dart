import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snap_craft/services/ocr_service.dart';

void main() {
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

    test('extractWindowsTextWithRunner가 환경변수 전달·정상 출력 트림·실패 오류를 처리한다', () async {
      String? passedEnvPath;
      final ok = await OcrService.instance.extractWindowsTextWithRunner(
        'C:\\temp/shot\u20191.png',
        (executable, arguments, {environment}) async {
          expect(executable, 'powershell.exe');
          expect(arguments, contains('-Command'));
          passedEnvPath = environment?['SNAPCRAFT_OCR_IMAGE_PATH'];
          return ProcessResult(0, 0, '  Hello Windows OCR\r\nLine 2  \r\n', '');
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
    });
  });
}
