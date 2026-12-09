using EOCDispatcherPortal.Web.Data;

namespace EOCDispatcherPortal.Web.Services;

/// <summary>Writes lines of the admin audit trail. Call <see cref="Add"/>, then save the context in the same unit of work as the change itself.</summary>
public class AuditService(EocDbContext db, TimeProvider time)
{
    public void Add(string actor, string action, string details) =>
        db.Audit.Add(new AuditEntry
        {
            AtUtc = time.GetUtcNow().UtcDateTime,
            Actor = Trim(actor, 100),
            Action = Trim(action, 100),
            Details = Trim(details, 1000),
        });

    private static string Trim(string s, int max) => s.Length <= max ? s : s[..max];
}
