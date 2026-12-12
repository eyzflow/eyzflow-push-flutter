import 'package:url_launcher/url_launcher.dart';

/// Opens a notification's link. Returns whether something opened it.
typedef EYZFlowLinkOpener = Future<bool> Function(Uri link);

const _refused = {'file', 'javascript', 'data', 'content', 'about'};

/// The link as a [Uri], or null when it is empty, malformed or of a scheme
/// the package never opens (`file:`, `javascript:`, `data:`, `content:`).
Uri? parseNotificationLink(String? link) {
  final trimmed = link?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme) return null;
  final scheme = uri.scheme.toLowerCase();
  if (_refused.contains(scheme)) return null;
  if ((scheme == 'http' || scheme == 'https') && uri.host.isEmpty) return null;
  return uri;
}

/// The default opener: https links in the app that claims them or the
/// browser, the app's own deep links through the platform.
Future<bool> openNotificationLink(Uri link) async {
  final web = link.scheme == 'https' || link.scheme == 'http';
  try {
    return await launchUrl(
      link,
      mode: web ? LaunchMode.externalApplication : LaunchMode.platformDefault,
    );
  } on Object {
    return false;
  }
}
