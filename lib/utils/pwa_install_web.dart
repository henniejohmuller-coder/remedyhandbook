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
    // beforeinstallprompt often fires before Flutter initialises.
    // If index.html already captured it, mark available immediately so
    // that initState() reads the correct value on first build.
    if (js.context.hasProperty('_pwaInstallEvent') &&
        js.context['_pwaInstallEvent'] != null) {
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

  /// Triggers the browser's native install dialog.
  static void trigger() {
    js.context.callMethod('pwaInstall');
  }
}
