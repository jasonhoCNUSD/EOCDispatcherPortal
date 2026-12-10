using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

namespace EOCDispatcherPortal.UnitTests;

public class AppendOnlyTests : IDisposable
{
    private readonly SqliteConnection _conn = new("Data Source=:memory:");
    private readonly EocDbContext _db;

    public AppendOnlyTests()
    {
        _conn.Open();
        _db = new EocDbContext(new DbContextOptionsBuilder<EocDbContext>().UseSqlite(_conn).Options);
        _db.Database.Migrate();
        var inc = new Incident { Name = "t", StartedUtc = DateTime.UtcNow, LastEntryUtc = DateTime.UtcNow };
        _db.Incidents.Add(inc);
        _db.SaveChanges();
        _db.Entries.Add(new StatusEntry { IncidentId = inc.Id, SiteId = 1, SiteName = "Auburndale", Zone = 1, SubmittedUtc = DateTime.UtcNow, DispatcherName = "a", Seat = 1, DispatcherLabel = "D1-Z1" });
        _db.SaveChanges();
    }

    public void Dispose() { _db.Dispose(); _conn.Dispose(); }

    [Fact(DisplayName = "Reports: a saved report can never be edited")]
    public void Entry_CannotBeEdited()
    {
        _db.Entries.First().DispatchNotes = "changed";
        Assert.Throws<InvalidOperationException>(() => _db.SaveChanges());
    }

    [Fact(DisplayName = "Reports: a saved report can never be deleted")]
    public void Entry_CannotBeDeleted()
    {
        _db.Entries.Remove(_db.Entries.First());
        Assert.Throws<InvalidOperationException>(() => _db.SaveChanges());
    }

    [Fact(DisplayName = "Audit trail: a saved audit line can never be edited or deleted")]
    public void Audit_IsAppendOnly()
    {
        _db.Audit.Add(new AuditEntry { AtUtc = DateTime.UtcNow, Actor = "a", Action = "x", Details = "" });
        _db.SaveChanges();
        _db.Audit.First().Details = "changed";
        Assert.Throws<InvalidOperationException>(() => _db.SaveChanges());
        _db.ChangeTracker.Clear();
        _db.Audit.Remove(_db.Audit.First());
        Assert.Throws<InvalidOperationException>(() => _db.SaveChanges());
    }

    [Fact(DisplayName = "Schools: the starting list has 58 sites across Zones 1 to 5")]
    public void SeedList_IsLoaded()
    {
        Assert.Equal(58, _db.Sites.Count());
        Assert.Equal([1, 2, 3, 4, 5], _db.Sites.Select(s => s.Zone).Distinct().OrderBy(z => z).ToArray());
    }
}
