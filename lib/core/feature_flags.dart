/// Feature flags for the in-progress rewrites. Flip to false to fall back to
/// the previous behaviour.
const bool kNewDownloadsScreen = true;

/// The compact downloads layout (storage strip, grouped episodes, one action
/// per row). Default ON; Settings → Downloads can flip it back per device so
/// the previous screen stays reachable without a rebuild.
const bool kDownloadsV2 = true;
const bool kContinueWatchingRow = true;
const bool kNewPlayerScreen = true;
