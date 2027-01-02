namespace ContosoPortal.Notices;

/// <summary>
/// A notice that anyone may read.
/// </summary>
public sealed record PublicNotice(DateOnly PublishedOn, string Title, string Summary);

/// <summary>
/// The notices shown to visitors who have not signed in.
/// </summary>
public static class PublicNotices
{
    /// <summary>
    /// Gets the published notices, newest first.
    /// </summary>
    public static IReadOnlyList<PublicNotice> All { get; } =
    [
        new(new DateOnly(2026, 2, 2), "Planned maintenance", "The portal is unavailable on 14 February from 06:00 to 08:00 UTC."),
        new(new DateOnly(2026, 1, 15), "New support hours", "Support is open from 08:00 to 18:00 UTC on working days.")
    ];
}
