/// The notice this build shows (`packages/copy/consent-notice-v1.md`, in
/// `consent_en.arb`). Changing the words means a new version here and in
/// `app_config.consent_notice_version`.
library;

const shownNoticeVersion = 'v1';

/// Whether the server asks for agreement to a later notice than this build
/// has the words for.
bool noticeIsNewer(String server, {String shown = shownNoticeVersion}) {
  int number(String version) =>
      int.tryParse(version.replaceFirst('v', '')) ?? 0;
  return number(server) > number(shown);
}
