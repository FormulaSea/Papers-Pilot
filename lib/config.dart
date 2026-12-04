/// The PaperPilot server the app talks to (no trailing slash).
/// Can be overridden at build time with `--dart-define=PP_SERVER=http://...` for local testing.
const String kDefaultServer = String.fromEnvironment(
  'PP_SERVER',
  defaultValue: 'https://ibpaperpilot.onrender.com',
);

/// App name shown in the UI.
const String kAppName = 'PaperPilot';

/// Set by the Release workflow (--dart-define); local builds use these defaults.
const String kAppVersion = String.fromEnvironment('PP_VERSION', defaultValue: '1.1.0');
const int kAppBuild = int.fromEnvironment('PP_BUILD', defaultValue: 10100);

/// "owner/repo" of the GitHub repository whose Releases the app updates from.
/// Filled in automatically by the workflows.
const String kReleaseRepo = String.fromEnvironment('PP_REPO');

/// Optional: a full URL to latest.json, to update from somewhere other than GitHub
/// (for example the school server). Takes priority over [kReleaseRepo].
const String kUpdateFeedUrl = String.fromEnvironment('PP_UPDATE_URL');
