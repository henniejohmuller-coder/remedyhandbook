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
    // Register DOM listeners first, then tell index.html we're ready.
    // index.html's pwaFlutterReady() re-dispatches pwaInstallAvailable if the
    // beforeinstallprompt event already arrived before Dart initialised.
    html.document.addEventListener('pwaInstallAvailable', (e) {
      _available = true;
      onAvailable?.call();
    });
    html.document.addEventListener('pwaInstallDone', (e) {
      _available = false;
      onDone?.call();
    });

    // Signal index.html that listeners are in place; triggers replay if needed.
    try {
      js.context.callMethod('pwaFlutterReady');
    } catch (_) {
      // pwaFlutterReady not defined — older build, ignore.
    }
  }

  /// Triggers the browser's native install dialog.
  static void trigger() {
    js.context.callMethod('pwaInstall');
  }
}
