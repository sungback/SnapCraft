import 'dart:io';

/// 미사용 `pubspec.yaml` 의존성과 `lib/main.dart`에서 도달 불가능한 고립 Dart 파일을 검사합니다.
void main() {
  final pubspecFile = File('pubspec.yaml');
  if (!pubspecFile.existsSync()) {
    stderr.writeln('ERROR: pubspec.yaml을 찾을 수 없습니다.');
    exitCode = 1;
    return;
  }

  final libDir = Directory('lib');
  if (!libDir.existsSync()) {
    stderr.writeln('ERROR: lib/ 디렉터리를 찾을 수 없습니다.');
    exitCode = 1;
    return;
  }

  final libFiles =
      libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => _normalizePath(f.path))
          .toList()
        ..sort();

  final libContents = <String, String>{
    for (final path in libFiles) path: File(path).readAsStringSync(),
  };

  final dependencies = _parseDependencies(pubspecFile.readAsLinesSync());
  final usedPackages = <String>{};
  final packageImportRe = RegExp(
    r'''(?:import|export)\s+['"]package:([^/'"]+)/''',
  );
  for (final content in libContents.values) {
    for (final match in packageImportRe.allMatches(content)) {
      usedPackages.add(match.group(1)!);
    }
  }

  final unusedDeps =
      dependencies.where((d) => !usedPackages.contains(d)).toList()..sort();

  final directiveRe = RegExp(r'''(?:import|export|part)\s+['"]([^'"]+)['"]''');
  final libFileSet = libFiles.toSet();
  final graph = <String, List<String>>{};
  for (final entry in libContents.entries) {
    final targets = <String>[];
    for (final match in directiveRe.allMatches(entry.value)) {
      final resolved = _resolveLocalImport(entry.key, match.group(1)!);
      if (resolved != null && libFileSet.contains(resolved)) {
        targets.add(resolved);
      }
    }
    graph[entry.key] = targets;
  }

  final visited = <String>{};
  const entryPoint = 'lib/main.dart';
  if (libFileSet.contains(entryPoint)) {
    final stack = <String>[entryPoint];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      if (!visited.add(current)) continue;
      stack.addAll(graph[current] ?? const <String>[]);
    }
  }

  final orphanFiles = libFiles.where((f) => !visited.contains(f)).toList()
    ..sort();

  if (unusedDeps.isNotEmpty) {
    stderr.writeln('미사용 dependencies 발견 (${unusedDeps.length}개):');
    for (final dep in unusedDeps) {
      stderr.writeln('  - $dep');
    }
  }

  if (orphanFiles.isNotEmpty) {
    stderr.writeln(
      'lib/main.dart에서 도달 불가능한 고립 파일 발견 (${orphanFiles.length}개):',
    );
    for (final file in orphanFiles) {
      stderr.writeln('  - $file');
    }
  }

  if (unusedDeps.isNotEmpty || orphanFiles.isNotEmpty) {
    exitCode = 1;
    return;
  }

  stdout.writeln(
    'Quality check passed: ${dependencies.length} dependencies, ${libFiles.length} lib files verified.',
  );
}

List<String> _parseDependencies(List<String> lines) {
  final deps = <String>[];
  var inDeps = false;
  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;

    if (!line.startsWith(' ') && !line.startsWith('\t')) {
      inDeps = trimmed == 'dependencies:';
      continue;
    }

    if (!inDeps) continue;
    // Only top-level keys under dependencies: (2-space indent).
    final match = RegExp(r'^  ([a-zA-Z0-9_]+):').firstMatch(line);
    if (match != null) {
      final pkg = match.group(1)!;
      if (pkg != 'flutter') {
        deps.add(pkg);
      }
    }
  }
  return deps;
}

String? _resolveLocalImport(String sourcePath, String directive) {
  if (directive.startsWith('dart:')) return null;
  if (directive.startsWith('package:snap_craft/')) {
    return _normalizePath(
      'lib/${directive.substring('package:snap_craft/'.length)}',
    );
  }
  if (directive.startsWith('package:')) return null;

  final lastSlash = sourcePath.lastIndexOf('/');
  final baseDir = lastSlash == -1 ? '' : sourcePath.substring(0, lastSlash);
  return _normalizePath(baseDir.isEmpty ? directive : '$baseDir/$directive');
}

String _normalizePath(String path) {
  final parts = path.replaceAll('\\', '/').split('/');
  final normalized = <String>[];
  for (final part in parts) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (normalized.isNotEmpty) normalized.removeLast();
    } else {
      normalized.add(part);
    }
  }
  return normalized.join('/');
}
