import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:una/una.dart';
import 'package:webview_cef/webview_cef.dart';

import '../preview/device_chassis_painter.dart';
import '../preview/preview_bootstrap.dart';
import '../preview/preview_cache_purge.dart';
import '../preview/preview_device.dart';
import '../preview/preview_mode_controller.dart';
import '../preview/preview_phase.dart';
import '../preview/preview_screenshot_server.dart';
import '../preview/preview_status_overlay.dart';
import '../preview/registration_code_toast.dart';
import '../preview/preview_surface_sync.dart';
import '../preview/preview_theme.dart';
import '../process/serverpod_process.dart';

/// The project the shared CEF profile last served.
///
/// The profile behind the preview (HTTP cache, localStorage, service workers,
/// cookies) is global to the CEF request context — it survives the per-project
/// webview. Each run of the app is served on whatever free port `flutter run
/// -d web-server` picked, so two projects usually get different origins, but
/// ports are reused and nothing guarantees it; without a clear, the next
/// project's first load could be answered out of the previous project's
/// state. Module-level because the pane's State unmounts when a project
/// closes; the profile does not.
String? _cefProfileProjectPath;

class PreviewPane extends StatefulWidget {
  const PreviewPane({
    super.key,
    required this.process,
    required this.mode,
    this.onWindowDrag,
  });

  final ServerpodProcessController process;
  final PreviewModeController mode;

  /// Moves the window from the device's top bezel. Null where the window has
  /// a title bar to move it by.
  final VoidCallback? onWindowDrag;

  @override
  State<PreviewPane> createState() => PreviewPaneState();
}

class PreviewPaneState extends State<PreviewPane> {
  WebViewController? _controller;
  bool _initializing = false;
  bool _managerReady = false;
  String? _error;
  int _lastReloadToken = 0;
  Brightness? _appliedBrightness;

  /// The URL the current webview was created for. The runner publishes the
  /// app's URL, and an app relaunched by it can come back on another port.
  Uri? _loadedUrl;

  late PreviewView _lastView;
  late Brightness _lastModeBrightness;
  int _surfaceSyncGeneration = 0;
  int _revealGeneration = 0;

  bool get _shouldLoad => widget.process.previewReady;

  /// Hard-reloads the preview.
  ///
  /// [recoverIfStalled] is for a reload that is part of the first load — the
  /// one a project switch does. A reload that a hot restart asked for must
  /// not recover through another hot restart, or a page that never starts
  /// would restart the app forever.
  Future<void> reload({bool recoverIfStalled = false}) async {
    if (!_shouldLoad) return;
    final controller = _controller;
    if (controller == null || !controller.value) {
      await _ensureWebView();
      return;
    }
    final revealGeneration = ++_revealGeneration;
    bool isCancelled() =>
        !mounted ||
        _controller != controller ||
        revealGeneration != _revealGeneration;
    try {
      // Hard reload, and it has to be hard on both sides: a service worker or a
      // Cache Storage entry outlives the navigation and would answer the new
      // document out of the previous build, and a plain navigation re-serves
      // the cached `main.dart.js` — so a rebuilt app would look unchanged.
      await _purgePageCaches(controller);
      if (isCancelled()) return;
      await controller.reloadIgnoreCache();
      final started = await _waitForFlutterMain(
        controller,
        isCancelled: isCancelled,
      );
      if (isCancelled()) return;
      // A page whose app never started would be revealed blank and
      // announced as running. A hot restart is what brings it back by hand.
      if (!started &&
          recoverIfStalled &&
          await widget.process.recoverStalledPreview()) {
        return;
      }
      if (isCancelled()) return;
      // The theme shim is injected at load start with the brightness captured
      // when the webview was created, so a reload resets it — re-apply.
      _appliedBrightness = null;
      await _applyPreviewTheme(widget.mode.previewBrightness);
      if (isCancelled()) return;
      widget.process.markPreviewLive();
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  void initState() {
    super.initState();
    widget.process.addListener(_onProcessChanged);
    _lastView = widget.mode.view;
    _lastModeBrightness = widget.mode.previewBrightness;
    widget.mode.addListener(_onModeChanged);
    previewCaptureSlot.attach(_capture);
    if (_shouldLoad) {
      unawaited(_ensureWebView());
    }
  }

  /// What an agent's screenshot request captures (`PreviewScreenshotServer`):
  /// the page itself, at its size in logical (CSS) pixels — 390×844 for the
  /// portrait phone — not the phone frame around it. Nothing while the app is still loading behind the
  /// overlay, which would capture a page the user cannot see.
  Future<Uint8List?> _capture() async {
    final controller = _controller;
    if (controller == null || !controller.value) return null;
    if (widget.process.phase.showsLoadingOverlay) return null;
    try {
      return await controller.captureScreenshot();
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(covariant PreviewPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.process != widget.process) {
      oldWidget.process.removeListener(_onProcessChanged);
      widget.process.addListener(_onProcessChanged);
    }
    if (oldWidget.mode != widget.mode) {
      oldWidget.mode.removeListener(_onModeChanged);
      widget.mode.addListener(_onModeChanged);
      _onModeChanged();
    }
  }

  void _onProcessChanged() {
    if (!mounted) return;

    final shouldLoad = widget.process.previewReady;
    final reloadToken = widget.process.previewReloadToken;

    if (!shouldLoad && _controller != null) {
      _tearDownWebView();
      return;
    }
    if (shouldLoad &&
        _controller != null &&
        !_initializing &&
        widget.process.previewUrl != _loadedUrl) {
      _tearDownWebView();
      unawaited(_ensureWebView());
      return;
    }
    if (shouldLoad && _controller == null && !_initializing) {
      unawaited(_ensureWebView());
      return;
    }
    if (shouldLoad &&
        reloadToken != _lastReloadToken &&
        reloadToken > 0 &&
        _controller != null) {
      _lastReloadToken = reloadToken;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) reload();
      });
    }
    setState(() {});
  }

  /// View mode and brightness live in the controller now; this reacts to them
  /// exactly the way the old local setters did.
  void _onModeChanged() {
    if (!mounted) return;
    final mode = widget.mode;
    if (mode.view != _lastView) {
      _lastView = mode.view;
      _requestSurfaceSync();
    }
    if (mode.previewBrightness != _lastModeBrightness) {
      _lastModeBrightness = mode.previewBrightness;
      unawaited(_applyPreviewTheme(mode.previewBrightness));
    }
    setState(() {});
  }

  void _requestSurfaceSync() {
    unawaited(_burstSyncPreviewSurface());
  }

  Future<void> _burstSyncPreviewSurface() async {
    final controller = _controller;
    if (controller == null || !controller.value || !mounted) return;

    _surfaceSyncGeneration++;
    final generation = _surfaceSyncGeneration;

    await burstSyncPreviewSurface(
      controller,
      context: context,
      phoneViewport: widget.mode.view.viewport,
      isCancelled: () => !mounted || generation != _surfaceSyncGeneration,
    );
  }

  Future<void> _ensureWebView() async {
    if (!_shouldLoad || _initializing) return;
    _initializing = true;
    _error = null;
    if (mounted) setState(() {});

    try {
      if (!_managerReady) {
        await WebviewManager().initialize(
          userAgent: 'AppStudio/1.0 (Chromium CEF)',
        );
        _managerReady = true;
      }

      await _disposeController();
      _appliedBrightness = null;

      final isDark = widget.mode.previewBrightness == Brightness.dark;
      final scripts = InjectUserScripts()
        ..add(
          UserScript(
            previewThemeShimScript(isDark: isDark),
            ScriptInjectTime.LOAD_START,
          ),
        )
        ..add(UserScript(previewBootstrapScript, ScriptInjectTime.LOAD_START));

      final controller = WebviewManager().createWebView(
        loading: const SizedBox.shrink(),
        injectUserScripts: scripts,
      );
      _controller = controller;
      controller.addListener(_onWebViewReadyChanged);
      final url = widget.process.previewUrl!;
      _loadedUrl = url;
      // Created at the size and scale it will be shown at, not left to be
      // sized once the surface is mounted. That only happens when this method
      // has finished — on a project switch, after the whole first load — and
      // a browser still at its 1x1 default by then has started the app in a
      // single pixel.
      await controller.initialize(
        url.toString(),
        initialSize: _initialSurfaceSize(),
        devicePixelRatio: _devicePixelRatio(),
      );
      _appliedBrightness = widget.mode.previewBrightness;
      _lastReloadToken = widget.process.previewReloadToken;
      final projectPath = widget.process.session.projectPath;
      final staleProfile =
          projectPath != null &&
          _cefProfileProjectPath != null &&
          _cefProfileProjectPath != projectPath;
      if (staleProfile) {
        // The profile still holds the previous project's state for this same
        // origin. Clear it, and only then mark the profile as ours — a failed
        // clear lands in the catch below and stays due on the next attempt.
        await controller.clearBrowsingData(url.origin);
        _cefProfileProjectPath = projectPath;
        // The initial navigation above may already have been answered out of
        // the old state; reload() re-fetches past every cache and keeps the
        // overlay up until this project's own app is live.
        await reload(recoverIfStalled: true);
      } else {
        if (projectPath != null) {
          _cefProfileProjectPath = projectPath;
        }
        _onWebViewReadyChanged();
      }
    } catch (e) {
      _error = e.toString();
      await _disposeController();
    } finally {
      _initializing = false;
      if (mounted) {
        setState(() {});
        // Every process change that landed mid-init was skipped — a new URL,
        // a stop, a reload — and nothing would ask again until the runner
        // next notified, which a page that never connects never makes it do.
        // Not after a failure: that would retry the failed init at once, and
        // forever.
        if (_error == null) _onProcessChanged();
      }
    }
  }

  /// The size the browser is created at: the device's viewport, or on
  /// desktop the room this pane has.
  Size _initialSurfaceSize() {
    Size? available;
    if (mounted) {
      final box = context.findRenderObject();
      if (box is RenderBox && box.hasSize) available = box.size;
    }
    return previewInitialSurfaceSize(widget.mode.view, available: available);
  }

  /// Read without subscribing: this runs outside build, and may run from
  /// [initState].
  double _devicePixelRatio() {
    final mediaQuery = mounted
        ? context.getInheritedWidgetOfExactType<MediaQuery>()
        : null;
    return mediaQuery?.data.devicePixelRatio ??
        WidgetsBinding
            .instance
            .platformDispatcher
            .implicitView
            ?.devicePixelRatio ??
        1.0;
  }

  Future<void> _applyPreviewTheme(Brightness brightness) async {
    if (_appliedBrightness == brightness) return;
    final controller = _controller;
    if (controller == null || !controller.value) return;
    try {
      await controller.executeJavaScript(
        previewThemeApplyCall(isDark: brightness == Brightness.dark),
      );
      _appliedBrightness = brightness;
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _tearDownWebView() {
    _revealGeneration++;
    _error = null;
    _lastReloadToken = 0;
    _appliedBrightness = null;
    _loadedUrl = null;
    unawaited(
      _disposeController().then((_) {
        if (mounted) setState(() {});
      }),
    );
  }

  void _onWebViewReadyChanged() {
    final controller = _controller;
    if (controller == null || !controller.value) return;
    unawaited(_revealWhenAppReady(controller));
  }

  Future<void> _revealWhenAppReady(WebViewController controller) async {
    final revealGeneration = ++_revealGeneration;
    bool isCancelled() =>
        !mounted ||
        _controller != controller ||
        revealGeneration != _revealGeneration;
    final started = await _waitForFlutterMain(
      controller,
      isCancelled: isCancelled,
    );
    if (isCancelled()) return;
    // See [reload]: a hot restart's own hard reload reveals the page instead.
    if (!started && await widget.process.recoverStalledPreview()) return;
    if (isCancelled()) return;
    widget.process.markPreviewLive();
    if (mounted) setState(() {});
  }

  /// Drops the caches that live inside the page, so the reload cannot be
  /// answered out of the previous build.
  ///
  /// Bounded and best-effort: the purge is asynchronous and there is no way to
  /// await it from here, so a page that never raises the flag costs a second
  /// and reloads anyway. Not reloading is the worse failure.
  Future<void> _purgePageCaches(WebViewController controller) async {
    const maxAttempts = 5;
    const delay = Duration(milliseconds: 200);
    try {
      await controller.executeJavaScript(previewCachePurgeScript);
    } catch (_) {
      return;
    }
    for (var i = 0; i < maxAttempts; i++) {
      try {
        final done = await controller.evaluateJavascript(
          previewCachesPurgedFlag,
        );
        if (done == true || done == 'true') return;
      } catch (_) {
        return;
      }
      await Future<void>.delayed(delay);
    }
  }

  /// Keeps the overlay up until Flutter web has actually started. True once
  /// it has; false when it was cancelled or timed out first.
  ///
  /// A freshly created project's app reaches `main()` about 2.3 s after
  /// navigation on an idle Mac, so the 8 s here leaves room for one that is
  /// still compiling the server and starting Postgres.
  Future<bool> _waitForFlutterMain(
    WebViewController controller, {
    required bool Function() isCancelled,
  }) async {
    // Bootstrap may wait ~2.5s for DWDS before calling `$dartRunMain`.
    const maxAttempts = 40;
    const delay = Duration(milliseconds: 200);
    for (var i = 0; i < maxAttempts; i++) {
      if (isCancelled()) return false;
      try {
        final result = await controller.evaluateJavascript(
          'window.\$dartMainExecuted === true || '
          'document.querySelector("flt-glass-pane, flt-scene-host, flutter-view") != null',
        );
        if (result == true || result == 'true') return true;
      } catch (_) {}
      await Future<void>.delayed(delay);
    }
    return false;
  }

  Future<void> _disposeController() async {
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    controller.removeListener(_onWebViewReadyChanged);
    try {
      await controller.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    previewCaptureSlot.detach(_capture);
    widget.process.removeListener(_onProcessChanged);
    widget.mode.removeListener(_onModeChanged);
    unawaited(_disposeController());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.mode.view;
    final registrationCode = widget.process.registrationCode;
    final toast = registrationCode == null
        ? null
        : Positioned(
            top: 32,
            left: 12,
            right: 12,
            child: Align(
              alignment: Alignment.topCenter,
              child: RegistrationCodeToast(
                code: registrationCode,
                onDismiss: widget.process.dismissRegistrationCode,
              ),
            ),
          );

    if (!view.isDevice) {
      return Stack(
        fit: StackFit.expand,
        children: [_buildSurfaceStack(view), ?toast],
      );
    }
    return DeviceViewport(
      view: view,
      onWindowDrag: widget.onWindowDrag,
      overlay: toast,
      child: _buildSurfaceStack(view),
    );
  }

  Widget _buildSurfaceStack(PreviewView view) {
    final controller = _controller;
    final phase = widget.process.phase;
    final processError = widget.process.error;
    final overlayError = _error ?? processError;
    final cefReady = controller != null && !_initializing && controller.value;
    final cefLoading = _shouldLoad && !cefReady && overlayError == null;

    Widget surface;
    if (cefReady) {
      surface = ValueListenableBuilder<bool>(
        valueListenable: controller,
        builder: (context, ready, _) {
          if (!ready) {
            return const ColoredBox(color: Color(0xFF12122A));
          }
          return PreviewSurfaceSync(
            controller: controller,
            explicitSize: view.viewport,
            child: controller.webviewWidget,
          );
        },
      );
    } else {
      surface = const ColoredBox(color: Color(0xFF12122A));
    }

    // At a fractional scale, such as Windows' 125%, the page's canvas rounds
    // down to whole pixels and leaves a transparent sliver along the screen's
    // edge. Kept clear of the edge, the backdrop lets the bezel show there,
    // not a bright line beside a dark app.
    final inset =
        view.isDevice ? 2 / MediaQuery.devicePixelRatioOf(context) : 0.0;

    return Stack(
      fit: StackFit.expand,
      children: [
        // CEF composites with an alpha channel, so anything the page leaves
        // unpainted would show the shell through. Back it with the previewed
        // app's own light/dark, not App Studio's.
        Padding(
          key: const ValueKey('preview-backdrop-inset'),
          padding: EdgeInsets.all(inset),
          child: ColoredBox(
            key: const ValueKey('preview-backdrop'),
            color: previewBackdropColor(widget.mode.previewBrightness),
          ),
        ),
        surface,
        PreviewStatusOverlay(
          phase: phase,
          errorMessage: overlayError,
          cefLoading: cefLoading,
        ),
      ],
    );
  }
}

/// A phone or a tablet, drawn at the frame's natural size and scaled to fill
/// the box it is given — which the window's geometry made the frame's own
/// size times its scale, so nothing is letterboxed.
///
/// The page inside is always the device's viewport in CSS pixels: a tablet
/// scaled to fit the screen is scaled as a picture, and the app inside it
/// lays out as it would on the real device.
class DeviceViewport extends StatelessWidget {
  const DeviceViewport({
    super.key,
    required this.view,
    required this.child,
    this.onWindowDrag,
    this.overlay,
  });

  final PreviewView view;
  final Widget child;

  /// Moves the window from the device's top bezel, when the window has no
  /// title bar of its own.
  final VoidCallback? onWindowDrag;

  /// Drawn over the device, unscaled.
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    final spec = view.spec!;
    final frame = view.frame!;
    final viewport = view.viewport!;
    final drag = onWindowDrag;

    return Stack(
      fit: StackFit.expand,
      children: [
        FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: frame.width,
            height: frame.height,
            child: Stack(
              children: [
                _DeviceFrame(
                  spec: spec,
                  landscape: view.isLandscape,
                  child: SizedBox(
                    width: viewport.width,
                    height: viewport.height,
                    child: child,
                  ),
                ),
                if (drag != null)
                  Positioned(
                    key: const ValueKey('device-drag-area'),
                    top: 0,
                    left: spec.outerRadius,
                    right: spec.outerRadius,
                    height: spec.bezel + spec.overhang,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => drag(),
                    ),
                  ),
              ],
            ),
          ),
        ),
        ?overlay,
      ],
    );
  }
}

class _DeviceFrame extends StatelessWidget {
  const _DeviceFrame({
    required this.spec,
    required this.landscape,
    required this.child,
  });

  final DeviceSpec spec;
  final bool landscape;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDarkShell = UnaTheme.of(context).brightness == Brightness.dark;
    final inset = spec.bezel + spec.overhang;
    final screenRadius = BorderRadius.circular(spec.screenRadius);

    return CustomPaint(
      painter: DeviceChassisPainter(
        spec: spec,
        landscape: landscape,
        dark: isDarkShell,
      ),
      child: Padding(
        padding: EdgeInsets.all(inset),
        child: DecoratedBox(
          // The glass edge: a hairline over the screen where it meets the
          // bezel, which is what makes the screen read as set into the body.
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: screenRadius,
            border: Border.all(color: const Color(0xB3000000)),
          ),
          child: ClipRRect(borderRadius: screenRadius, child: child),
        ),
      ),
    );
  }
}
