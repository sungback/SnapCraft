import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'controllers/update_coordinator.dart';
import 'controllers/workspace_controller.dart';
import 'models/annotation.dart';
import 'models/capture_item.dart';
import 'services/agent_template_service.dart';
import 'services/export_service.dart';
import 'services/hotkey_service.dart';
import 'services/startup_service.dart';
import 'services/tray_service.dart';
import 'services/update_service.dart';
import 'theme/app_colors.dart';
import 'widgets/agent_template_dialog.dart';
import 'widgets/annotation_canvas.dart';
import 'widgets/bottom_status_bar.dart';
import 'widgets/empty_workspace.dart';
import 'widgets/history_sidebar.dart';
import 'widgets/ocr_result_dialog.dart';
import 'widgets/pinned_capture_view.dart';
import 'widgets/shortcut_settings_dialog.dart';
import 'widgets/top_toolbar.dart';
import 'widgets/update_dialog.dart';

/// 앱 진입점: 창 옵션을 초기화하고 메인 UI를 실행합니다.
/// `--start-minimized` 인자가 있으면 창을 띄우지 않고 트레이 상주 상태로 조용히 시작합니다.
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final startMinimized = args.contains('--start-minimized');

  await windowManager.ensureInitialized();

  final windowOptions = WindowOptions(
    size: const Size(1180, 780),
    minimumSize: const Size(880, 580),
    center: true,
    // Windows에서 backgroundColor를 지정하면 window_manager가
    // SetWindowCompositionAttribute(ACCENT_ENABLE_GRADIENT)를 호출하여
    // DWM 기본 타이틀바의 최소화/최대화/닫기 버튼을 덮어쓰는 문제가 발생하므로 macOS에서만 지정
    backgroundColor: Platform.isMacOS ? AppColors.background : null,
    titleBarStyle: TitleBarStyle.normal,
    windowButtonVisibility: true,
    title: 'SnapCraft - 화면 캡처 & 마크업',
  );

  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.setResizable(true);
    await windowManager.setMinimizable(true);
    await windowManager.setMaximizable(true);
    await windowManager.setClosable(true);
    await windowManager.setPreventClose(true);
    if (!startMinimized) {
      await windowManager.show();
      await windowManager.focus();
    }
  });

  runApp(const SnapCraftApp());
}

/// SnapCraft 최상위 MaterialApp 루트 위젯(다크 테마 고정)
class SnapCraftApp extends StatelessWidget {
  const SnapCraftApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SnapCraft',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        scaffoldBackgroundColor: AppColors.background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.primary,
          brightness: Brightness.dark,
          surface: AppColors.surface,
        ),
      ),
      home: const SnapCraftHomeScreen(),
    );
  }
}

/// 메인 작업 화면: 상단 툴바, 좌측 히스토리 사이드바, 중앙 캔버스, 하단 상태바를 조율합니다.
class SnapCraftHomeScreen extends StatefulWidget {
  const SnapCraftHomeScreen({super.key});

  @override
  State<SnapCraftHomeScreen> createState() => _SnapCraftHomeScreenState();
}

class _SnapCraftHomeScreenState extends State<SnapCraftHomeScreen>
    with WindowListener {
  final WorkspaceController _controller = WorkspaceController();
  final GlobalKey<AnnotationCanvasState> _canvasKey =
      GlobalKey<AnnotationCanvasState>();
  late final UpdateCoordinator _updateCoordinator;

  bool _isPinned = false;
  bool _isTogglingPin = false;
  bool _isSidebarVisible = true;
  Size? _savedWindowSize;
  Offset? _savedWindowPosition;

  @override
  void initState() {
    super.initState();
    _updateCoordinator = UpdateCoordinator(
      onNewReleaseAvailable: _notifyNewRelease,
    );
    _controller.addListener(_onControllerChanged);
    windowManager.addListener(this);
    _initServices();
    _controller.loadExportSettings();
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    windowManager.removeListener(this);
    _updateCoordinator.dispose();
    _controller.dispose();
    TrayService.instance.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (_isPinned && !_isTogglingPin && _controller.selectedItem == null) {
      unawaited(_togglePinMode());
    }
  }

  /// 창 닫기(X) 버튼 처리:
  /// 캡처 중이 아닐 때만 동작하며, 트레이 상주 옵션이 켜져 있으면 종료 대신 창을 숨깁니다.
  @override
  Future<void> onWindowClose() async {
    if (!_controller.isCapturing) {
      if (TrayService.instance.closeToTray) {
        await windowManager.hide();
      } else {
        await _controller.flushPersistence();
        TrayService.instance.dispose();
        exit(0);
      }
    }
  }

  /// 트레이나 메뉴에서 창을 다시 열 때 최소화 상태를 풀고 전면으로 포커스합니다.
  Future<void> _showAppWindow() async {
    final isMinimized = await windowManager.isMinimized();
    if (isMinimized) {
      await windowManager.restore();
    }
    await windowManager.show();
    await windowManager.focus();
    unawaited(_updateCoordinator.checkIfCooldownElapsed());
  }

  /// 앱 시작 시 임시 파일 정리 → 자동 실행/단축키/트레이 초기화 → 업데이트 확인 순으로 준비합니다.
  Future<void> _initServices() async {
    unawaited(ExportService.instance.cleanStaleFiles());
    unawaited(UpdateService.instance.cleanStaleUpdateFiles());
    await StartupService.instance.init();
    if (!mounted) return;
    await HotkeyService.instance.initialize(_controller.triggerCapture);
    if (!mounted) return;
    await TrayService.instance.init(
      onShowWindow: _showAppWindow,
      onTriggerCapture: _controller.triggerCapture,
      onBeforeQuit: _controller.flushPersistence,
    );
    if (!mounted) return;
    await _updateCoordinator.init();
    if (!mounted) return;
    await AgentTemplateService.instance.load();
    if (!mounted) return;
    await _controller.loadPersistedHistory();
    if (!mounted) return;
    setState(() {});

    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateCoordinator.checkSilently();
      });
    }
  }

  void _showSnackBar(
    String message, {
    Duration duration = const Duration(seconds: 2),
    double? width,
    SnackBarAction? action,
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: duration,
        behavior: SnackBarBehavior.floating,
        width: width,
        action: action,
      ),
    );
  }

  void _notifyNewRelease(ReleaseInfo info) {
    _showSnackBar(
      '새 버전(v${info.latestVersion})이 출시되었습니다! 현재 버전: v${info.currentVersion}',
      duration: const Duration(seconds: 6),
      width: 460,
      action: SnackBarAction(label: '업데이트', onPressed: _openUpdateDialog),
    );
  }

  Future<void> _extractText() async {
    final result = await _controller.extractText();
    if (!mounted) return;
    if (result.emptyMessage != null) {
      _showSnackBar(result.emptyMessage!, width: 360);
      return;
    }
    if (result.errorMessage != null) {
      _showSnackBar(
        result.errorMessage!,
        duration: const Duration(seconds: 3),
        width: 420,
      );
      return;
    }
    final text = result.text;
    if (text == null) return;

    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => OcrResultDialog(initialText: text),
    );
  }

  Future<void> _copyForAgent(String template) async {
    final ok = await _controller.copyForAgent(template);
    if (!mounted || !ok) return;
    _showSnackBar('에이전트용 프롬프트가 클립보드에 복사되었습니다!', width: 380);
  }

  Future<void> _copyToClipboard() async {
    final ok = await _controller.copyToClipboard();
    if (!mounted || !ok) return;
    _showSnackBar('클립보드에 복사되었습니다 (Cmd/Ctrl + V로 붙여넣기 가능)', width: 420);
  }

  Future<void> _saveToFile({bool chooseLocation = false}) async {
    final savedPath = await _controller.saveToFile(
      chooseLocation: chooseLocation,
    );
    if (!mounted || savedPath == null) return;
    _showSnackBar(
      'PNG 저장 완료: $savedPath',
      duration: const Duration(seconds: 3),
    );
  }

  /// 화면 최상단 핀 고정 모드(Always-on-Top)를 켜거나 끕니다.
  /// 켜기 전에 현재 창 크기와 위치를 기억해 두었다가, 해제할 때 원래대로 되돌립니다.
  Future<void> _togglePinMode() async {
    final current = _controller.selectedItem;
    if (_isTogglingPin || (!_isPinned && current == null)) return;
    _isTogglingPin = true;

    try {
      if (_isPinned) {
        try {
          await windowManager.setOpacity(1.0);
        } catch (_) {}
        try {
          await windowManager.setAlwaysOnTop(false);
        } catch (_) {}
        try {
          await windowManager.setMinimumSize(const Size(880, 580));
        } catch (_) {}
        if (_savedWindowSize != null) {
          try {
            await windowManager.setSize(_savedWindowSize!);
          } catch (_) {}
        }
        if (_savedWindowPosition != null) {
          try {
            await windowManager.setPosition(_savedWindowPosition!);
          } catch (_) {}
        }
        if (!mounted) return;
        setState(() {
          _isPinned = false;
        });
        _controller.setStatusMessage('핀 고정 모드가 해제되었습니다.');
      } else {
        final target = current!;
        if (!target.isImageLoaded) {
          await _controller.ensureItemImageLoaded(target);
          if (!mounted ||
              _controller.selectedItem?.id != target.id ||
              !target.isImageLoaded) {
            return;
          }
        }

        try {
          _savedWindowSize = await windowManager.getSize();
          _savedWindowPosition = await windowManager.getPosition();
        } catch (_) {}

        const targetW = 420.0;
        final ratio = target.height > 0 && target.width > 0
            ? target.height / target.width
            : 1.0;
        final targetH = (targetW * ratio).clamp(200.0, 600.0) + 48.0;

        await windowManager.setMinimumSize(const Size(240, 180));
        await windowManager.setAlwaysOnTop(true);
        await windowManager.setSize(Size(targetW, targetH));
        if (!mounted) return;
        setState(() {
          _isPinned = true;
        });
        _controller.setStatusMessage('화면 핀 고정 모드 (항상 최상단)');
      }
    } finally {
      _isTogglingPin = false;
    }
  }

  /// 텍스트 입력창 편집 중이 아닐 때만 콜백을 실행합니다.
  void _ifNotEditing(VoidCallback action) {
    final focusWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (focusWidget is EditableText) return;
    action();
  }

  /// 텍스트 입력창 편집 중이거나 핀 고정 모드일 때는 외부 이미지 열기(`Cmd/Ctrl+O`)를 실행하지 않습니다.
  void _handleOpenImageShortcut() => _ifNotEditing(() {
    if (_isPinned) return;
    unawaited(_controller.openImageFile());
  });

  /// 텍스트 입력창 편집 중이거나 핀 고정 모드일 때는 캔버스 이미지 붙여넣기(`Cmd/Ctrl+V`)를 가로채지 않습니다.
  void _handlePasteShortcut() => _ifNotEditing(() {
    if (_isPinned) return;
    unawaited(_controller.importFromClipboard());
  });

  /// 텍스트 입력창 편집 중이거나 자르기 모드일 때는 `Delete/Backspace`로 주석을 지우지 않습니다.
  void _handleDeleteKey() {
    _ifNotEditing(() {
      if (_controller.isCropping) return;
      if (_controller.selectedAnnotationId != null) {
        _controller.deleteSelectedAnnotation();
      }
    });
  }

  void _handleEscapeKey() {
    if (_controller.isCountingDown) {
      _controller.cancelPendingCapture();
    } else if (_isPinned) {
      unawaited(_togglePinMode());
    } else if (_controller.isCropping) {
      _controller.cancelCrop();
    } else if (_controller.selectedAnnotationId != null) {
      _ifNotEditing(() => _controller.selectAnnotation(null));
    }
  }

  Future<void> _openAgentTemplateDialog() async {
    await showAgentTemplateDialog(
      context,
      service: AgentTemplateService.instance,
      onUpdated: () {
        if (mounted) setState(() {});
      },
    );
  }

  Future<void> _openShortcutSettings() async {
    await showDialog<void>(
      context: context,
      builder: (_) => ShortcutSettingsDialog(
        onShortcutsUpdated: () {
          unawaited(TrayService.instance.updateContextMenu());
          _controller.setStatusMessage('글로벌 단축키 설정이 업데이트되었습니다.');
        },
      ),
    );
  }

  Future<void> _openUpdateDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => UpdateDialog(
        initialReleaseInfo: _updateCoordinator.latestReleaseInfo,
        onBeforeExit: () async {
          await _controller.flushPersistence();
          TrayService.instance.dispose();
        },
      ),
    );
    if (!mounted) return;
    _updateCoordinator.syncFromService();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_controller, _updateCoordinator]),
      builder: (context, _) {
        final current = _controller.selectedItem;

        final isPinnedView =
            _isPinned && current != null && current.isImageLoaded;

        return CallbackShortcuts(
          bindings: _shortcutBindings(),
          child: Focus(
            autofocus: true,
            child: isPinnedView
                ? PinnedCaptureView(
                    canvasKey: _canvasKey,
                    captureItem: current,
                    selectedTool: _controller.selectedTool,
                    selectedColor: _controller.selectedColor,
                    strokeWidth: _controller.strokeWidth,
                    onAddAnnotation: _controller.addAnnotation,
                    selectedAnnotationId: _controller.selectedAnnotationId,
                    onSelectAnnotation: _controller.selectAnnotation,
                    onUpdateAnnotation: _controller.updateAnnotation,
                    onDeleteAnnotation: _controller.deleteSelectedAnnotation,
                    onCopyClipboard: _copyToClipboard,
                    onUnpin: _togglePinMode,
                  )
                : Scaffold(
                    body: Column(
                      children: [
                        TopToolbar(
                          hasActiveCapture: current != null,
                          isCapturing: _controller.isCapturing,
                          selectedTool: _controller.selectedTool,
                          selectedColor: _controller.selectedColor,
                          strokeWidth: _controller.strokeWidth,
                          canUndo: current != null && current.canUndo,
                          canRedo: current != null && current.canRedo,
                          canClear:
                              current != null && current.annotations.isNotEmpty,
                          onTriggerCapture: _controller.triggerCapture,
                          onSelectTool: _controller.selectTool,
                          onSelectColor: _controller.selectColor,
                          onSelectStrokeWidth: _controller.selectStrokeWidth,
                          onUndo: _controller.undo,
                          onRedo: _controller.redo,
                          onClearAnnotations: _controller.clearAnnotations,
                          onCopyClipboard: _copyToClipboard,
                          onSaveFile: _saveToFile,
                          saveDirectory: _controller.saveDirectory,
                          autoSaveEnabled: _controller.autoSaveEnabled,
                          isExportBusy: _controller.isExportBusy,
                          onChooseSaveDirectory:
                              _controller.changeSaveDirectory,
                          onClearSaveDirectory: () =>
                              _controller.changeSaveDirectory(clear: true),
                          onToggleAutoSave: _controller.toggleAutoSave,
                          onSaveFileAs: () => _saveToFile(chooseLocation: true),
                          onOpenShortcutSettings: _openShortcutSettings,
                          onOpenUpdateDialog: _openUpdateDialog,
                          availableUpdateVersion:
                              _updateCoordinator.availableUpdateVersion,
                          isCropping: _controller.isCropping,
                          onToggleCrop: _controller.toggleCrop,
                          onExtractText: _extractText,
                          onCopyForAgent: _copyForAgent,
                          isPinned: _isPinned,
                          onTogglePin: _togglePinMode,
                          onOpenImageFile: _controller.openImageFile,
                          hasSelectedAnnotation:
                              _controller.selectedAnnotationId != null,
                          onDeleteSelectedAnnotation:
                              _controller.deleteSelectedAnnotation,
                          captureDelaySeconds: _controller.captureDelaySeconds,
                          isCountingDown: _controller.isCountingDown,
                          onCycleCaptureDelay: _controller.cycleCaptureDelay,
                          agentTemplates:
                              AgentTemplateService.instance.templates,
                          onManageAgentTemplates: _openAgentTemplateDialog,
                          exportHalfScale: _controller.exportHalfScale,
                          beautifyExport: _controller.beautifyExport,
                          onToggleExportHalfScale:
                              _controller.toggleExportHalfScale,
                          onToggleBeautifyExport:
                              _controller.toggleBeautifyExport,
                        ),
                        Expanded(
                          child: Row(
                            children: [
                              if (_isSidebarVisible)
                                HistorySidebar(
                                  items: _controller.history,
                                  selectedItem: current,
                                  onSelectItem: _controller.selectItem,
                                  onDeleteItem: _controller.deleteCaptureItem,
                                  onToggleCollapse: () =>
                                      setState(() => _isSidebarVisible = false),
                                )
                              else
                                Container(
                                  width: 28,
                                  decoration: const BoxDecoration(
                                    color: AppColors.statusBar,
                                    border: Border(
                                      right: BorderSide(
                                        color: AppColors.divider,
                                      ),
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      const SizedBox(height: 10),
                                      Tooltip(
                                        message: '최근 캡처 목록 펼치기',
                                        child: InkWell(
                                          onTap: () => setState(
                                            () => _isSidebarVisible = true,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          child: const Padding(
                                            padding: EdgeInsets.all(4),
                                            child: Icon(
                                              Icons.chevron_right_rounded,
                                              size: 18,
                                              color: Colors.white54,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              Expanded(
                                child: Container(
                                  color: AppColors.background,
                                  child: current == null
                                      ? EmptyWorkspaceView(
                                          onTriggerCapture:
                                              _controller.triggerCapture,
                                        )
                                      : !current.isImageLoaded
                                      ? _buildLoadingCanvasPlaceholder(current)
                                      : AnnotationCanvas(
                                          key: _canvasKey,
                                          captureItem: current,
                                          selectedTool:
                                              _controller.selectedTool,
                                          selectedColor:
                                              _controller.selectedColor,
                                          strokeWidth: _controller.strokeWidth,
                                          onAddAnnotation:
                                              _controller.addAnnotation,
                                          selectedAnnotationId:
                                              _controller.selectedAnnotationId,
                                          onSelectAnnotation:
                                              _controller.selectAnnotation,
                                          onUpdateAnnotation:
                                              _controller.updateAnnotation,
                                          onDeleteAnnotation: _controller
                                              .deleteSelectedAnnotation,
                                          isCropping: _controller.isCropping,
                                          cropRect: _controller.cropRect,
                                          onCropRectChanged:
                                              _controller.setCropRect,
                                          onApplyCrop: _controller.applyCrop,
                                          onCancelCrop: _controller.cancelCrop,
                                        ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        BottomStatusBar(
                          statusMessage: _controller.statusMessage,
                          currentItem: current,
                          hideWindowDuringCapture:
                              _controller.hideWindowDuringCapture,
                          onToggleHideWindow:
                              _controller.toggleHideWindowDuringCapture,
                          appVersion: _updateCoordinator.appVersion,
                        ),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }

  Map<ShortcutActivator, VoidCallback> _shortcutBindings() => {
    const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () =>
        _ifNotEditing(_controller.undo),
    const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
        _ifNotEditing(_controller.undo),
    const SingleActivator(
      LogicalKeyboardKey.keyZ,
      meta: true,
      shift: true,
    ): () =>
        _ifNotEditing(_controller.redo),
    const SingleActivator(
      LogicalKeyboardKey.keyZ,
      control: true,
      shift: true,
    ): () =>
        _ifNotEditing(_controller.redo),
    const SingleActivator(LogicalKeyboardKey.keyC, meta: true): () =>
        _ifNotEditing(() => unawaited(_copyToClipboard())),
    const SingleActivator(LogicalKeyboardKey.keyC, control: true): () =>
        _ifNotEditing(() => unawaited(_copyToClipboard())),
    const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () =>
        _ifNotEditing(() => unawaited(_saveToFile())),
    const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
        _ifNotEditing(() => unawaited(_saveToFile())),
    const SingleActivator(LogicalKeyboardKey.keyO, meta: true):
        _handleOpenImageShortcut,
    const SingleActivator(LogicalKeyboardKey.keyO, control: true):
        _handleOpenImageShortcut,
    const SingleActivator(LogicalKeyboardKey.keyV, meta: true):
        _handlePasteShortcut,
    const SingleActivator(LogicalKeyboardKey.keyV, control: true):
        _handlePasteShortcut,
    const SingleActivator(LogicalKeyboardKey.delete): _handleDeleteKey,
    const SingleActivator(LogicalKeyboardKey.backspace): _handleDeleteKey,
    const SingleActivator(LogicalKeyboardKey.escape): _handleEscapeKey,
    const SingleActivator(LogicalKeyboardKey.enter): () => _ifNotEditing(() {
      if (!_isPinned && _controller.isCropping) _controller.applyCrop();
    }),
    const SingleActivator(LogicalKeyboardKey.equal, meta: true): () =>
        _canvasKey.currentState?.zoomIn(),
    const SingleActivator(LogicalKeyboardKey.equal, control: true): () =>
        _canvasKey.currentState?.zoomIn(),
    const SingleActivator(LogicalKeyboardKey.numpadAdd, meta: true): () =>
        _canvasKey.currentState?.zoomIn(),
    const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true): () =>
        _canvasKey.currentState?.zoomIn(),
    const SingleActivator(LogicalKeyboardKey.minus, meta: true): () =>
        _canvasKey.currentState?.zoomOut(),
    const SingleActivator(LogicalKeyboardKey.minus, control: true): () =>
        _canvasKey.currentState?.zoomOut(),
    const SingleActivator(LogicalKeyboardKey.numpadSubtract, meta: true): () =>
        _canvasKey.currentState?.zoomOut(),
    const SingleActivator(
      LogicalKeyboardKey.numpadSubtract,
      control: true,
    ): () =>
        _canvasKey.currentState?.zoomOut(),
    const SingleActivator(LogicalKeyboardKey.digit0, meta: true): () =>
        _canvasKey.currentState?.resetZoom(),
    const SingleActivator(LogicalKeyboardKey.digit0, control: true): () =>
        _canvasKey.currentState?.resetZoom(),
    const SingleActivator(LogicalKeyboardKey.numpad0, meta: true): () =>
        _canvasKey.currentState?.resetZoom(),
    const SingleActivator(LogicalKeyboardKey.numpad0, control: true): () =>
        _canvasKey.currentState?.resetZoom(),
    const SingleActivator(LogicalKeyboardKey.keyV): () =>
        _ifNotEditing(() => _controller.selectTool(AnnotationTool.select)),
    const SingleActivator(LogicalKeyboardKey.keyP): () =>
        _ifNotEditing(() => _controller.selectTool(AnnotationTool.pen)),
    const SingleActivator(LogicalKeyboardKey.keyH): () =>
        _ifNotEditing(() => _controller.selectTool(AnnotationTool.highlighter)),
    const SingleActivator(LogicalKeyboardKey.keyR): () =>
        _ifNotEditing(() => _controller.selectTool(AnnotationTool.rectangle)),
    const SingleActivator(LogicalKeyboardKey.keyO): () =>
        _ifNotEditing(() => _controller.selectTool(AnnotationTool.ellipse)),
    const SingleActivator(LogicalKeyboardKey.keyA): () =>
        _ifNotEditing(() => _controller.selectTool(AnnotationTool.arrow)),
    const SingleActivator(LogicalKeyboardKey.keyT): () =>
        _ifNotEditing(() => _controller.selectTool(AnnotationTool.text)),
    const SingleActivator(LogicalKeyboardKey.keyN): () =>
        _ifNotEditing(() => _controller.selectTool(AnnotationTool.stepCounter)),
    const SingleActivator(LogicalKeyboardKey.keyM): () =>
        _ifNotEditing(() => _controller.selectTool(AnnotationTool.redaction)),
    const SingleActivator(LogicalKeyboardKey.keyB): () =>
        _ifNotEditing(() => _controller.selectTool(AnnotationTool.blur)),
    const SingleActivator(LogicalKeyboardKey.keyC): () => _ifNotEditing(() {
      if (!_isPinned) _controller.toggleCrop();
    }),
  };

  Widget _buildLoadingCanvasPlaceholder(CaptureItem item) {
    final thumb = item.thumbnailImage;
    return Center(
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (thumb != null)
            Opacity(
              opacity: 0.35,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: RawImage(image: thumb, fit: BoxFit.contain),
              ),
            ),
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(strokeWidth: 2.5),
              SizedBox(height: 12),
              Text(
                '이미지 불러오는 중...',
                style: TextStyle(fontSize: 13, color: Colors.white70),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
