/// The notice this build shows (`packages/copy/consent-notice-v3.md`, in
/// `consent_en.arb`); where the data is and who handles it come from the
/// server. Changing the words means a new version here, on the website and in
/// `get_public_config().notice_words_version`, with a migration that asks
/// everyone to agree again.
library;

const shownNoticeVersion = 'v3';

/// Whether the server's notice has later words than this build does.
bool noticeIsNewer(String server, {String shown = shownNoticeVersion}) {
  int number(String version) =>
      int.tryParse(version.replaceFirst('v', '')) ?? 0;
  return number(server) > number(shown);
}
