/// Represents a user within the Avafli system.
///
/// Only [id] is required; everything else is optional and the SDK captures what's
/// missing (email via its capture screen, name via the winner prize-claim form).
/// Phone is optional.
///
/// Example:
/// ```dart
/// final user = AvafliUser(id: 'user123');
/// ```
class AvafliUser {
  /// Your app's unique user ID (Firebase UID, database ID, etc.).
  ///
  /// Sent to the backend as `publisherUserId` on device registration (3.3.6)
  /// and on the email / profile submissions, so a player you already know is
  /// recognised on a new device and continues their existing account rather
  /// than starting over on Day 1. Use the same stable id as your own system.
  /// A guest ([guest]) sends none on registration; the email and profile
  /// submissions carry the SDK-minted `avafli_guest_…` id, which never links
  /// accounts. See [publisherUserId] for exactly what goes on the wire.
  final String id;

  /// User's first name (optional — the SDK collects it at prize-claim if missing)
  final String firstName;

  /// User's last name (optional — the SDK collects it at prize-claim if missing)
  final String lastName;

  /// Optional phone number
  final String? phone;

  /// The user's email from YOUR authenticated session (optional).
  ///
  /// When supplied, the Avafli capture screen shows it pre-filled and READ-ONLY —
  /// the user cannot swap in a different address. Deliberate: Avafli links
  /// accounts across devices by email, so a free-typed address lets a user
  /// attach themselves to someone else's record, and a partner-authenticated
  /// address is the most reliable destination for a winner notification.
  ///
  /// Supplying it never records any consent — the user still ticks the boxes
  /// and submits inside the Avafli flow. A malformed value is ignored and the
  /// field stays editable.
  ///
  /// This is a plain email STRING. For an app with no signed-in user, don't
  /// pass anything here — use [AvafliUser.guest] as the entire `user:` value
  /// instead (`user: AvafliUser.guest`).
  final String? email;

  /// A guest session — the person is not signed in to YOUR app (or your app
  /// has no accounts). The SDK mints a stable per-install guest id
  /// (`avafli_guest_…`) and uses it for attribution, so there is always a real
  /// identifier without your integration fabricating one. The Avafli experience
  /// is fully functional for guests; when your user signs in, call configure
  /// again with the real user and attribution upgrades in place — the streak
  /// is device-anchored and unaffected.
  static const AvafliUser guest =
      AvafliUser(id: '', firstName: '', lastName: '');

  /// True when this value is the [guest] sentinel.
  bool get isGuest => id.isEmpty;

  /// What registration sends as `publisherUserId`: the trimmed [id], or null
  /// for [guest], a blank id, or one of the SDK's own minted guest ids
  /// (`avafli_guest_…` / `winr_guest_…`), which identify an install, not a
  /// person. Null means the field is omitted from the request.
  String? get publisherUserId {
    final v = id.trim();
    if (v.isEmpty) return null;
    if (v.startsWith('avafli_guest_') || v.startsWith('winr_guest_')) {
      return null;
    }
    return v;
  }

  /// Creates a new [AvafliUser].
  ///
  /// Only [id] is required; [firstName] and [lastName] default to empty and the
  /// SDK captures them later (at prize-claim if the user wins).
  const AvafliUser({
    required this.id,
    this.firstName = '',
    this.lastName = '',
    this.phone,
    this.email,
  });

  @override
  String toString() => 'AvafliUser(id: $id)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AvafliUser && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
