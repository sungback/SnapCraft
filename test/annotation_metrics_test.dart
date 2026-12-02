import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_craft/models/annotation.dart';

void main() {
  group('AnnotationItem 치수 및 hitTest 일관성', () {
    test('stepCounterRadius는 렌더링/hitBounds/hitTest에서 동일한 클램프를 사용한다', () {
      const thin = AnnotationItem(
        id: 's1',
        tool: AnnotationTool.stepCounter,
        color: Colors.red,
        strokeWidth: 2.0,
        points: [Offset(100, 100)],
        text: '1',
      );
      expect(thin.stepCounterRadius, 14.0);
      expect(thin.hitBounds.width, closeTo((14.0 + 6) * 2, 0.001));
      expect(thin.hitTest(const Offset(114, 100), tolerance: 0), isTrue);
      expect(thin.hitTest(const Offset(115, 100), tolerance: 0), isFalse);

      const thick = AnnotationItem(
        id: 's2',
        tool: AnnotationTool.stepCounter,
        color: Colors.blue,
        strokeWidth: 12.0,
        points: [Offset(100, 100)],
        text: '2',
      );
      expect(thick.stepCounterRadius, 36.0);
      expect(thick.hitBounds.width, closeTo((36.0 + 6) * 2, 0.001));
      expect(thick.hitTest(const Offset(136, 100), tolerance: 0), isTrue);
      expect(thick.hitTest(const Offset(137, 100), tolerance: 0), isFalse);
    });

    test('textFontSize는 렌더링과 hitBounds에서 동일하게 계산된다', () {
      const item = AnnotationItem(
        id: 't1',
        tool: AnnotationTool.text,
        color: Colors.white,
        strokeWidth: 10.0,
        points: [Offset(20, 30)],
        text: 'Hello',
      );
      expect(item.textFontSize, 45.0);
      expect(item.hitBounds.left, 12.0);
      expect(item.hitBounds.top, 22.0);
      expect(item.hitTest(const Offset(25, 35), tolerance: 0), isTrue);
    });
  });
}
