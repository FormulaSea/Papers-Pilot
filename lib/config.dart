/// The server the app ships with. The legacy-host fallback is allowed only while [kDefaultServer] equals this.
const String kShippedDefaultServer = 'https://www.paperpilot.page';

/// The PaperPilot server the app talks to (no trailing slash).
/// Can be overridden at build time with `--dart-define=PP_SERVER=http://...` for local testing.
const String kDefaultServer = String.fromEnvironment(
  'PP_SERVER',
  defaultValue: 'https://www.paperpilot.page',
);

/// Automatic fallback host serving the same Render backend if DNS or TLS on [kDefaultServer] fails.
const String kFallbackServer = String.fromEnvironment(
  'PP_FALLBACK_SERVER',
  defaultValue: 'https://ibpaperpilot.onrender.com',
);

/// App name shown in the UI.
const String kAppName = 'Studylantern';

/// Set by the Release workflow (--dart-define); local builds use these defaults.
const String kAppVersion = String.fromEnvironment('PP_VERSION', defaultValue: '1.12.0');
const int kAppBuild = int.fromEnvironment('PP_BUILD', defaultValue: 11200);

/// "owner/repo" of the GitHub repository whose Releases the app updates from.
/// Filled in automatically by the workflows.
const String kReleaseRepo = String.fromEnvironment('PP_REPO');

/// Optional: a full URL to latest.json, to update from somewhere other than GitHub
/// (for example the school server). Takes priority over [kReleaseRepo].
const String kUpdateFeedUrl = String.fromEnvironment('PP_UPDATE_URL');
