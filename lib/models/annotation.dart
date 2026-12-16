import 'dart:math' as math;
import 'dart:ui';

/// 마크업 편집 도구 종류
enum AnnotationTool {
  select('선택', '주석 선택·이동·삭제'),
  pen('펜', '자유 곡선 그리기'),
  highlighter('형광펜', '반투명 형광펜 강조'),
  rectangle('사각형', '사각형 테두리 (Shift: 정사각형)'),
  ellipse('타원', '타원 테두리 (Shift: 원)'),
  arrow('화살표', '방향 지시 화살표 (Shift: 45도 스냅)'),
  text('텍스트', '클릭한 위치에 텍스트 삽입'),
  stepCounter('번호', '클릭한 위치에 순차적 번호(①, ②, ③) 스탬프 삽입'),
  redaction('보안 가림', '드래그한 영역을 불투명 검정색으로 가리고 자동 복사 (색상·굵기 무관)'),
  blur('블러', '드래그한 영역을 흐리게 처리하고 자동 복사 (굵기로 강도 조절)');

  final String label;
  final String tooltip;
  const AnnotationTool(this.label, this.tooltip);
}

/// 마크업 팔레트 기본 색상 목록
const List<Color> annotationPaletteColors = [
  Color(0xFFFF3B30), // Red
  Color(0xFFFF9500), // Orange
  Color(0xFFFFCC00), // Yellow
  Color(0xFF34C759), // Green
  Color(0xFF00C7BE), // Teal
  Color(0xFF007AFF), // Blue
  Color(0xFFAF52DE), // Purple
  Color(0xFFFFFFFF), // White
];

/// 마크업 선 굵기 프리셋
const List<double> annotationStrokeWidths = [3.0, 5.0, 9.0];

/// 선택된 주석의 크기·끝점 조절용 핸들 위치
enum AnnotationResizeHandle {
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  arrowStart,
  arrowEnd,
}

/// 단일 마크업(주석) 요소 데이터 모델
/// 모든 좌표(points)는 원본 이미지 픽셀 좌표계(0..imageWidth, 0..imageHeight)로 저장됩니다.
class AnnotationItem {
  final String id;
  final AnnotationTool tool;
  final Color color;
  final double strokeWidth;
  final List<Offset> points;
  final String? text;

  const AnnotationItem({
    required this.id,
    required this.tool,
    required this.color,
    required this.strokeWidth,
    required this.points,
    this.text,
  });

  AnnotationItem copyWith({
    String? id,
    AnnotationTool? tool,
    Color? color,
    double? strokeWidth,
    List<Offset>? points,
    String? text,
  }) {
    return AnnotationItem(
      id: id ?? this.id,
      tool: tool ?? this.tool,
      color: color ?? this.color,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      points: points ?? this.points,
      text: text ?? this.text,
    );
  }

  /// JSON 직렬화(히스토리 영속화 저장용)
  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'tool': tool.name,
      'color': color.toARGB32(),
      'strokeWidth': strokeWidth,
      'points': points
          .map((p) => <double>[p.dx, p.dy])
          .toList(growable: false),
      if (text != null) 'text': text,
    };
  }

  /// JSON 역직렬화. 알 수 없는 도구명이나 손상된 데이터는 예외 대신 `null`을 반환합니다.
  static AnnotationItem? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final toolName = json['tool'];
    final colorValue = json['color'];
    final strokeWidthValue = json['strokeWidth'];
    final rawPoints = json['points'];
    final rawText = json['text'];

    if (id is! String ||
        id.isEmpty ||
        toolName is! String ||
        colorValue is! num ||
        strokeWidthValue is! num ||
        rawPoints is! List) {
      return null;
    }

    final tool = AnnotationTool.values.asNameMap()[toolName];
    if (tool == null) return null;

    final points = <Offset>[];
    for (final entry in rawPoints) {
      if (entry is! List || entry.length < 2) return null;
      final dx = entry[0];
      final dy = entry[1];
      if (dx is! num || dy is! num) return null;
      points.add(Offset(dx.toDouble(), dy.toDouble()));
    }

    if (rawText != null && rawText is! String) {
      return null;
    }

    return AnnotationItem(
      id: id,
      tool: tool,
      color: Color(colorValue.toInt()),
      strokeWidth: strokeWidthValue.toDouble(),
      points: List<Offset>.unmodifiable(points),
      text: rawText as String?,
    );
  }

  /// 모든 좌표를 지정된 오프셋만큼 이동한 복사본을 반환합니다(선택 도구로 주석 드래그 이동 시 사용).
  AnnotationItem translated(Offset delta) {
    return copyWith(
      points: points.map((pt) => pt + delta).toList(growable: false),
    );
  }

  /// 리사이즈(또는 화살표 끝점 이동)가 가능한 도구인지 여부
  bool get isResizable {
    switch (tool) {
      case AnnotationTool.rectangle:
      case AnnotationTool.ellipse:
      case AnnotationTool.redaction:
      case AnnotationTool.blur:
      case AnnotationTool.arrow:
        return points.length >= 2;
      case AnnotationTool.select:
      case AnnotationTool.pen:
      case AnnotationTool.highlighter:
      case AnnotationTool.text:
      case AnnotationTool.stepCounter:
        return false;
    }
  }

  /// 리사이즈 가능한 주석의 핸들 좌표 맵(원본 이미지 좌표계)
  Map<AnnotationResizeHandle, Offset> get resizeHandles {
    if (!isResizable) return const {};
    if (tool == AnnotationTool.arrow) {
      return {
        AnnotationResizeHandle.arrowStart: points.first,
        AnnotationResizeHandle.arrowEnd: points.last,
      };
    }
    final rect = boundingRect;
    return {
      AnnotationResizeHandle.topLeft: rect.topLeft,
      AnnotationResizeHandle.topRight: rect.topRight,
      AnnotationResizeHandle.bottomLeft: rect.bottomLeft,
      AnnotationResizeHandle.bottomRight: rect.bottomRight,
    };
  }

  /// 지정된 핸들을 [target] 위치로 이동한 새 주석 복사본을 반환합니다.
  AnnotationItem resized(AnnotationResizeHandle handle, Offset target) {
    if (!isResizable) return this;
    if (tool == AnnotationTool.arrow) {
      return switch (handle) {
        AnnotationResizeHandle.arrowStart => copyWith(
          points: [target, points.last],
        ),
        AnnotationResizeHandle.arrowEnd => copyWith(
          points: [points.first, target],
        ),
        _ => this,
      };
    }
    final rect = boundingRect;
    final anchor = switch (handle) {
      AnnotationResizeHandle.topLeft => rect.bottomRight,
      AnnotationResizeHandle.topRight => rect.bottomLeft,
      AnnotationResizeHandle.bottomLeft => rect.topRight,
      AnnotationResizeHandle.bottomRight => rect.topLeft,
      _ => rect.topLeft,
    };
    return copyWith(points: [anchor, target]);
  }

  /// 사각형/보안 가림/블러용 시작점~끝점 Rect 반환
  Rect get boundingRect {
    if (points.isEmpty) return Rect.zero;
    if (points.length == 1) {
      return Rect.fromPoints(points.first, points.first);
    }
    return Rect.fromPoints(points.first, points.last);
  }

  /// 스텝 카운터 원 반지름(원본 이미지 좌표계, 렌더링/히트테스트 공용)
  double get stepCounterRadius => (strokeWidth * 3.6).clamp(14.0, 36.0);

  /// 텍스트 주석 폰트 크기(원본 이미지 좌표계, 렌더링/히트테스트 공용)
  double get textFontSize => (strokeWidth * 4.5).clamp(16.0, 56.0);

  /// 블러 강도(sigma, 원본 이미지 좌표계, 렌더링 공용)
  double get blurSigma => (strokeWidth * 2.2).clamp(6.0, 28.0);

  /// 선택 하이라이트 및 히트 테스트용 바운딩 박스(원본 이미지 좌표계)
  Rect get hitBounds {
    if (points.isEmpty) return Rect.zero;

    switch (tool) {
      case AnnotationTool.stepCounter:
        return Rect.fromCircle(
          center: points.first,
          radius: stepCounterRadius + 6,
        );
      case AnnotationTool.text:
        final origin = points.first;
        final fontSize = textFontSize;
        final lines = (text ?? '').split('\n');
        var maxUnits = 1.0;
        for (final line in lines) {
          var units = 0.0;
          for (final rune in line.runes) {
            units += rune >= 0x1100 ? 1.02 : 0.65;
          }
          maxUnits = math.max(maxUnits, units);
        }
        final width = math.max(60.0, maxUnits * fontSize) + 16;
        final height = math.max(1, lines.length) * fontSize * 1.3 + 16;
        return Rect.fromLTWH(origin.dx - 8, origin.dy - 8, width, height);
      case AnnotationTool.rectangle:
      case AnnotationTool.ellipse:
      case AnnotationTool.redaction:
      case AnnotationTool.blur:
        return boundingRect.inflate(strokeWidth / 2 + 8);
      case AnnotationTool.select:
      case AnnotationTool.pen:
      case AnnotationTool.highlighter:
      case AnnotationTool.arrow:
        var minX = points.first.dx;
        var minY = points.first.dy;
        var maxX = points.first.dx;
        var maxY = points.first.dy;
        for (final pt in points) {
          minX = math.min(minX, pt.dx);
          minY = math.min(minY, pt.dy);
          maxX = math.max(maxX, pt.dx);
          maxY = math.max(maxY, pt.dy);
        }
        final pad = (tool == AnnotationTool.highlighter
                ? strokeWidth * 1.6
                : strokeWidth / 2) +
            8;
        return Rect.fromLTRB(minX, minY, maxX, maxY).inflate(pad);
    }
  }

  /// 지정된 이미지 좌표가 이 주석을 선택하는 범위 안에 있는지 판별합니다.
  bool hitTest(Offset imagePoint, {double tolerance = 14.0}) {
    if (points.isEmpty) return false;

    switch (tool) {
      case AnnotationTool.select:
        return false;
      case AnnotationTool.stepCounter:
        return (imagePoint - points.first).distance <=
            stepCounterRadius + tolerance;
      case AnnotationTool.text:
        return hitBounds.inflate(tolerance).contains(imagePoint);
      case AnnotationTool.rectangle:
      case AnnotationTool.ellipse:
      case AnnotationTool.redaction:
      case AnnotationTool.blur:
        return boundingRect.inflate(tolerance).contains(imagePoint);
      case AnnotationTool.arrow:
        if (points.length == 1) {
          return (imagePoint - points.first).distance <= tolerance;
        }
        return _distanceToSegment(imagePoint, points.first, points.last) <=
            tolerance + strokeWidth;
      case AnnotationTool.pen:
      case AnnotationTool.highlighter:
        final threshold = tolerance +
            (tool == AnnotationTool.highlighter
                ? strokeWidth * 1.6
                : strokeWidth / 2);
        if (points.length == 1) {
          return (imagePoint - points.first).distance <= threshold;
        }
        for (var i = 1; i < points.length; i++) {
          if (_distanceToSegment(imagePoint, points[i - 1], points[i]) <=
              threshold) {
            return true;
          }
        }
        return false;
    }
  }

  /// 점 `p`에서 선분 `a`~`b`까지의 최단 거리를 구합니다(화살표·펜·형광펜 히트 테스트용).
  static double _distanceToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq == 0) return (p - a).distance;
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq)
        .clamp(0.0, 1.0);
    final proj = Offset(a.dx + t * ab.dx, a.dy + t * ab.dy);
    return (p - proj).distance;
  }
}
