import 'package:flutter/material.dart';

// Which item of the bottom menu shows as "you are here".
//
// Normally that is the tab the user is in. A few pages are opened on top of
// another tab but belong to a different menu item: the Shop opened by a
// remedy's Buy button, or by Find's "Go to Products", or the Find page opened
// from Herbal Remedies to change the filters. While such a page is on screen,
// [push] makes the menu show the item the page belongs to; when the page is
// closed the menu goes back to what it showed before.
class NavHighlight {
  NavHighlight._();

  /// The menu item to show instead of the current tab; null = the tab itself.
  static final ValueNotifier<int?> notifier = ValueNotifier<int?>(null);

  /// Back to normal: the menu follows the tab again.
  static void reset() => notifier.value = null;

  /// Opens [route] on the current tab, like Navigator.push, and shows menu
  /// item [index] (0 Home, 1 Find, 2 Herbal Remedies, 3 Shop, 4 Favourites,
  /// 5 Profile) while that page is open.
  static Future<T?> push<T extends Object?>(
      BuildContext context, int index, Route<T> route) {
    final before = notifier.value;
    final opened = Navigator.of(context).push<T>(route);
    notifier.value = index;
    return opened.then((T? result) {
      notifier.value = before;
      return result;
    });
  }
}
