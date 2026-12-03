/// The PaperPilot server the app talks to (no trailing slash).
const String kDefaultServer = "https://ibpaperspilot.onrender.com";

/// App name shown in the UI.
const String kAppName = "PaperPilot";

/// Set by the Release workflow (--dart-define); local builds use these defaults.
const String kAppVersion = String.fromEnvironment('PP_VERSION', defaultValue: '1.0.1');
const int kAppBuild = int.fromEnvironment('PP_BUILD', defaultValue: 10001);

/// "owner/repo" of the GitHub repository whose Releases the app updates from.
/// Filled in automatically by the workflows.
const String kReleaseRepo = String.fromEnvironment('PP_REPO');

/// Optional: a full URL to latest.json, to update from somewhere other than GitHub
/// (for example the school server). Takes priority over [kReleaseRepo].
const String kUpdateFeedUrl = String.fromEnvironment('PP_UPDATE_URL');
