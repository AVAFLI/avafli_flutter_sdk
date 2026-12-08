import 'services/analytics/analytics_adapter.dart';

/// Optional behavior toggles for the Avafli SDK.
///
/// These are non-required settings that customize SDK behavior.
/// Pass them to [AvafliConfiguration.options] when configuring the SDK.
///
/// Example:
/// ```dart
/// final options = AvafliOptions(
///   logging: LoggingLevel.debug,
///   enablePushReminders: false,
/// );
/// ```
class AvafliOptions {
  /// Logging level for SDK debug output.
  final LoggingLevel logging;

  /// Custom analytics adapter for tracking events (see
  /// [AvafliAnalyticsEvents] for what the SDK emits).
  final AnalyticsAdapter? analyticsAdapter;

  /// Whether the SDK registers forwarded FCM tokens for streak reminders
  /// (default true). Reminders are sent through the publisher's own Firebase
  /// project, configured in the Avafli dashboard.
  final bool enablePushReminders;

  /// Whether the drawer plays haptic feedback (default true): a light tap
  /// on buttons, links and icons, a click on checkboxes, a firmer pulse when
  /// an email or code is accepted or a claim is sent, a buzz on a wrong
  /// code, and a short two-beat pattern for the daily entries celebration.
  /// Uses the platform's standard feedback on iOS and Android; a no-op
  /// elsewhere. Set to `false` to keep the drawer silent.
  final bool hapticsEnabled;

  /// Creates a new [AvafliOptions] instance with optional behavior toggles.
  const AvafliOptions({
    this.logging = LoggingLevel.error,
    this.analyticsAdapter,
    this.enablePushReminders = true,
    this.hapticsEnabled = true,
  });

  /// Creates a copy with the given fields replaced.
  AvafliOptions copyWith({
    LoggingLevel? logging,
    AnalyticsAdapter? analyticsAdapter,
    bool? enablePushReminders,
    bool? hapticsEnabled,
  }) {
    return AvafliOptions(
      logging: logging ?? this.logging,
      analyticsAdapter: analyticsAdapter ?? this.analyticsAdapter,
      enablePushReminders: enablePushReminders ?? this.enablePushReminders,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
    );
  }
}

/// Logging levels for SDK debug output.
enum LoggingLevel {
  /// No logging output
  none,

  /// Only error messages
  error,

  /// Error and info messages
  info,

  /// All messages including debug details
  debug,
}
