import Cocoa
import FlutterMacOS
import UserNotifications

class MainFlutterWindow: NSWindow {
  private var notificationsChannel: FlutterMethodChannel?
  private var windowChannel: FlutterMethodChannel?
  // Held for the window's lifetime: Sparkle's updater stops scheduling checks
  // the moment its controller is deallocated.
  private let sparkleUpdater = SparkleUpdater()

  // MARK: Window layout state

  /// What a floating layout changes on the window, captured once so a normal
  /// layout can put it back.
  private var normalStyleMask: NSWindow.StyleMask = []
  private var normalViewBackgroundColor: NSColor?

  /// The transparent room around the floating shapes, or nil while the window
  /// is an ordinary one.
  private var floatingMargin: CGFloat?

  /// Frames remembered per layout key for this run: leaving a resizable
  /// layout saves its frame, coming back to its key restores it.
  private var savedFrames: [String: NSRect] = [:]
  private var currentFrameKey: String?
  private var currentResizable = true
  private var dragMonitor: Any?

  /// Borderless windows refuse key/main status by default, which would leave
  /// the floating window unable to take keyboard input. Always-true is what a
  /// titled window answers anyway.
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }

  /// AppKit stops a window's top at the menu bar — but the floating window's
  /// top margin is transparent shadow room, so the *visible* panel stopped
  /// that far short of the top of the screen. While floating, allow exactly
  /// that margin past the visible top.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    guard let margin = floatingMargin else {
      return super.constrainFrameRect(frameRect, to: screen)
    }
    var rect = frameRect
    if let visible = (screen ?? self.screen)?.visibleFrame {
      let maxTop = visible.maxY + margin
      if rect.maxY > maxTop {
        rect.origin.y = maxTop - rect.height
      }
    }
    return rect
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    normalStyleMask = styleMask
    normalViewBackgroundColor = flutterViewController.backgroundColor

    // The Dart side shapes the window as soon as it runs (`applyLayout`);
    // this is only the floor until it does. `kStartWindowMinSize` in
    // lib/preview/project_window_geometry.dart.
    self.contentMinSize = NSSize(width: 640, height: 440)
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerNotificationsChannel(flutterViewController)
    registerWindowChannel(flutterViewController)
    sparkleUpdater.start(flutterViewController)

    super.awakeFromNib()
  }

  // MARK: - Window layout

  /// `dev.serverpod.appstudio/window`; the Dart side is
  /// lib/platform/app_window.dart, and the policy is in
  /// lib/preview/project_window_controller.dart.
  private func registerWindowChannel(_ controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "dev.serverpod.appstudio/window",
      binaryMessenger: controller.engine.binaryMessenger
    )
    windowChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "applyLayout":
        self.applyLayout(args: args)
        result(nil)
      case "visibleScreenSize":
        let visible = (self.screen ?? NSScreen.main)?.visibleFrame.size
        result(visible.map { ["width": Double($0.width), "height": Double($0.height)] })
      case "startDrag":
        self.startDrag()
        result(nil)
      case "windowButton":
        result(nil)
        switch args["button"] as? String {
        case "close": self.close()
        case "minimize": self.miniaturize(nil)
        default: break
        }
      case "setTitle":
        self.title = args["title"] as? String ?? "App Studio"
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private var flutterViewController: FlutterViewController? {
    contentViewController as? FlutterViewController
  }

  private func double(_ args: [String: Any], _ key: String) -> CGFloat {
    if let value = args[key] as? Double { return CGFloat(value) }
    if let value = args[key] as? Int { return CGFloat(value) }
    return 0
  }

  /// Makes the window an ordinary titled one or a borderless, see-through
  /// one, of the size Dart asked for. The size is the *content* size.
  private func applyLayout(args: [String: Any]) {
    let floating = args["floating"] as? Bool ?? false
    let size = NSSize(width: double(args, "width"), height: double(args, "height"))
    guard size.width > 0, size.height > 0 else { return }
    let minSize = NSSize(width: double(args, "minWidth"), height: double(args, "minHeight"))
    let resizable = !floating && (args["resizable"] as? Bool ?? true)
    let frameKey = args["frameKey"] as? String
    let anchor = args["anchor"] as? String ?? "center"
    let margin = double(args, "margin")

    let wasFloating = floatingMargin != nil
    // Leaving a resizable layout: remember where the user put it.
    if !wasFloating, currentResizable, let key = currentFrameKey,
       floating || key != frameKey {
      savedFrames[key] = frame
    }
    let sameLayout = !floating && !wasFloating && frameKey != nil && frameKey == currentFrameKey

    endDragTracking()
    if floating {
      if !wasFloating {
        styleMask = [.borderless, .miniaturizable]
        isOpaque = false
        backgroundColor = .clear
        // The panel and the device paint their own shadows; the window's
        // would hug whatever pixels happen to be opaque.
        hasShadow = false
        // Both layers must be clear or the desktop never shows through — see
        // the transparency recipe in FlutterViewController.h.
        flutterViewController?.backgroundColor = .clear
      }
      floatingMargin = margin
    } else {
      if wasFloating {
        styleMask = normalStyleMask
        isOpaque = true
        backgroundColor = .windowBackgroundColor
        hasShadow = true
        flutterViewController?.backgroundColor = normalViewBackgroundColor
      }
      floatingMargin = nil
      if resizable {
        styleMask.insert(.resizable)
      } else {
        styleMask.remove(.resizable)
      }
    }
    contentMinSize = resizable ? minSize : size
    contentMaxSize = resizable
      ? NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
      : size

    var target: NSRect
    if sameLayout {
      // The same window with a new minimum (the logs opened beside a
      // desktop preview): keep the user's size, growing only to the minimum.
      var content = contentRect(forFrameRect: frame)
      let grown = NSSize(
        width: max(content.width, minSize.width),
        height: max(content.height, minSize.height)
      )
      let top = content.maxY
      content.size = grown
      content.origin.y = top - grown.height
      target = frameRect(forContentRect: content)
    } else if !floating, let key = frameKey, let saved = savedFrames[key] {
      target = saved
    } else {
      let newSize = frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
      target = anchored(frame, to: newSize, anchor: anchor)
    }
    let visible = (screen ?? NSScreen.main)?.visibleFrame ?? target
    target = clamp(target, to: visible, overhang: floating ? margin : 0)
    setFrame(target, display: true)
    currentFrameKey = floating ? nil : frameKey
    currentResizable = resizable
    if floating != wasFloating {
      // The style-mask change can drop key status.
      makeKeyAndOrderFront(nil)
    }
  }

  /// [frame] resized to [size] with the named point kept where it was. The
  /// anchor names are in UI (top-left origin) terms; AppKit's y grows up.
  private func anchored(_ frame: NSRect, to size: NSSize, anchor: String) -> NSRect {
    switch anchor {
    case "topLeft":
      return NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
    case "topRight":
      return NSRect(
        x: frame.maxX - size.width, y: frame.maxY - size.height,
        width: size.width, height: size.height)
    default:
      return NSRect(
        x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
        width: size.width, height: size.height)
    }
  }

  /// Keeps [rect] on the visible screen; a floating window's transparent
  /// [overhang] may go past the edges, its shapes may not.
  private func clamp(_ rect: NSRect, to visible: NSRect, overhang: CGFloat) -> NSRect {
    let area = visible.insetBy(dx: -overhang, dy: -overhang)
    var result = rect
    if result.maxX > area.maxX { result.origin.x = area.maxX - result.width }
    if result.minX < area.minX { result.origin.x = area.minX }
    if result.maxY > area.maxY { result.origin.y = area.maxY - result.height }
    if result.minY < area.minY { result.origin.y = max(area.minY, area.maxY - result.height) }
    return result
  }

  /// Moves the window with a local event monitor while the mouse is down.
  ///
  /// Not `performDrag(with:)`: that hands the move to the window server,
  /// which enforces the stop-at-the-menu-bar rule itself and never consults
  /// `constrainFrameRect` — so the transparent top margin kept the panel from
  /// ever reaching the top of the screen. Tracking the move here,
  /// `setFrameOrigin` is unconstrained and the only clamp is our own: the
  /// shapes may touch the visible top, and the margin alone goes past it.
  private func startDrag() {
    guard let margin = floatingMargin else { return }
    endDragTracking()

    let startOrigin = frame.origin
    let startMouse = NSEvent.mouseLocation
    let windowHeight = frame.height

    dragMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDragged, .leftMouseUp]
    ) { [weak self] event in
      guard let self else { return event }
      if event.type == .leftMouseUp {
        self.endDragTracking()
        return event
      }
      let mouse = NSEvent.mouseLocation
      var origin = NSPoint(
        x: startOrigin.x + (mouse.x - startMouse.x),
        y: startOrigin.y + (mouse.y - startMouse.y)
      )
      // Clamp against the display the mouse is on, so a drag onto a second
      // screen honours that screen's top.
      let screenUnderMouse = NSScreen.screens.first {
        NSMouseInRect(mouse, $0.frame, false)
      }
      if let visible = (screenUnderMouse ?? self.screen)?.visibleFrame {
        let maxTop = visible.maxY + margin
        if origin.y + windowHeight > maxTop {
          origin.y = maxTop - windowHeight
        }
      }
      self.setFrameOrigin(origin)
      // Swallow the drag: Flutter already handed this gesture over.
      return nil
    }
  }

  private func endDragTracking() {
    if let monitor = dragMonitor {
      NSEvent.removeMonitor(monitor)
      dragMonitor = nil
    }
  }

  private func registerNotificationsChannel(_ controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "dev.serverpod.appstudio/notifications",
      binaryMessenger: controller.engine.binaryMessenger
    )
    notificationsChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "show" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      let title = args["title"] as? String ?? "App Studio"
      let body = args["body"] as? String ?? ""
      let force = args["force"] as? Bool ?? false
      self?.showNotification(title: title, body: body, force: force, result: result)
    }
  }

  private func showNotification(
    title: String,
    body: String,
    force: Bool,
    result: @escaping FlutterResult
  ) {
    // Avoid noise while the user is actively in the app.
    if !force && NSApp.isActive {
      result(nil)
      return
    }

    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { granted, error in
      if let error {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "auth_failed",
              message: error.localizedDescription,
              details: nil
            )
          )
        }
        return
      }
      guard granted else {
        DispatchQueue.main.async { result(nil) }
        return
      }

      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      content.sound = .default

      let request = UNNotificationRequest(
        identifier: UUID().uuidString,
        content: content,
        trigger: nil
      )
      center.add(request) { addError in
        DispatchQueue.main.async {
          if let addError {
            result(
              FlutterError(
                code: "post_failed",
                message: addError.localizedDescription,
                details: nil
              )
            )
          } else {
            result(nil)
          }
        }
      }
    }
  }
}
