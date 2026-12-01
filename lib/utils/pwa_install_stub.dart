/// No-op stub for non-web platforms.
class PwaNativeInstall {
  static bool get isAvailable => false;
  static void Function()? onAvailable;
  static void Function()? onDone;
  static void init() {}
  static void trigger() {}
}
