import 'package:flutter/foundation.dart';

import 'preview_device.dart';

/// The preview's device, how it is held and the previewed app's brightness —
/// and whether the side panel beside it is minimized.
///
/// Lifted out of the preview pane because the device reshapes the whole
/// window — a phone or a tablet floats beside the panel in a see-through
/// window, the desktop fills an ordinary one — and that is decided above the
/// pane, by `ProjectWindowController`.
class PreviewModeController extends ChangeNotifier {
  PreviewDevice _device = PreviewDevice.phone;
  PreviewOrientation _orientation = PreviewOrientation.portrait;
  Brightness _previewBrightness = Brightness.light;
  bool _panelCollapsed = false;

  PreviewDevice get device => _device;
  PreviewOrientation get orientation => _orientation;
  Brightness get previewBrightness => _previewBrightness;

  /// The side panel is minimized to a strip of icons. It reshapes the window
  /// as the device does, which is why it lives here.
  bool get panelCollapsed => _panelCollapsed;

  PreviewView get view => PreviewView(_device, _orientation);

  void setDevice(PreviewDevice device) {
    if (_device == device) return;
    _device = device;
    notifyListeners();
  }

  /// Ignored on the desktop, which has no orientation; the device keeps the
  /// one it was given for when it comes back.
  void setOrientation(PreviewOrientation orientation) {
    if (_orientation == orientation) return;
    _orientation = orientation;
    notifyListeners();
  }

  void setPreviewBrightness(Brightness brightness) {
    if (_previewBrightness == brightness) return;
    _previewBrightness = brightness;
    notifyListeners();
  }

  void setPanelCollapsed(bool collapsed) {
    if (_panelCollapsed == collapsed) return;
    _panelCollapsed = collapsed;
    notifyListeners();
  }

  void togglePanel() => setPanelCollapsed(!_panelCollapsed);

  /// Every project opens on an upright phone beside the full panel, whatever
  /// the last one used.
  void projectOpened() {
    if (_device == PreviewDevice.phone &&
        _orientation == PreviewOrientation.portrait &&
        !_panelCollapsed) {
      return;
    }
    _device = PreviewDevice.phone;
    _orientation = PreviewOrientation.portrait;
    _panelCollapsed = false;
    notifyListeners();
  }
}
