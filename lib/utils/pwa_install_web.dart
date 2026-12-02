import 'dart:html' as html;
import 'dart:js' as js;

/// Minimal native PWA install helper for web.
/// Listens for DOM events fired by index.html and exposes a single
/// trigger() method that calls window.pwaInstall() — which shows the
/// browser's own "Add to Home Screen" / "Install" dialog directly.
class PwaNativeInstall {
  static bool _available = false;

  /// True when the browser has fired beforeinstallprompt and the
  /// native install dialog can be triggered.
  static bool get isAvailable => _available;

  /// Called when the install button should become visible.
  static void Function()? onAvailable;

  /// Called when the install button should be hidden (after install
  /// or after the event is consumed).
  static void Function()? onDone;

  static void init() {
    // beforeinstallprompt almost always fires before Flutter initialises.
    // Check window._pwaInstallEvent via JS eval so we see the value that
    // index.html stored before the Dart runtime started.
    final alreadyCaptured = _jsHasInstallEvent();
    if (alreadyCaptured) {
      _available = true;
    }

    html.document.addEventListener('pwaInstallAvailable', (e) {
      _available = true;
      onAvailable?.call();
    });
    html.document.addEventListener('pwaInstallDone', (e) {
      _available = false;
      onDone?.call();
    });
  }

  /// Returns true if window._pwaInstallEvent is a non-null object.
  static bool _jsHasInstallEvent() {
    try {
      // Use JS eval to reliably read a window property set before Dart loaded.
      final result = js.context.callMethod('eval', [
        'typeof window._pwaInstallEvent === "object" && window._pwaInstallEvent !== null'
      ]);
      return result == true;
    } catch (_) {
      return false;
    }
  }

  /// Triggers the browser's native install dialog.
  static void trigger() {
    js.context.callMethod('pwaInstall');
  }
}
