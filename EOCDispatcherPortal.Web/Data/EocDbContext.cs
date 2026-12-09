using Microsoft.EntityFrameworkCore;

namespace EOCDispatcherPortal.Web.Data;

public class EocDbContext(DbContextOptions<EocDbContext> options) : DbContext(options)
{
    public DbSet<Site> Sites => Set<Site>();
    public DbSet<Incident> Incidents => Set<Incident>();
    public DbSet<StatusEntry> Entries => Set<StatusEntry>();
    public DbSet<SiteTriage> Triage => Set<SiteTriage>();
    public DbSet<AuditEntry> Audit => Set<AuditEntry>();

    protected override void OnModelCreating(ModelBuilder b)
    {
        b.Entity<Site>(e =>
        {
            e.Property(x => x.Name).HasMaxLength(100).IsRequired();
            e.HasData(SiteSeed.Sites);
        });
        b.Entity<Incident>(e =>
        {
            e.Property(x => x.Name).HasMaxLength(200).IsRequired();
            e.HasIndex(x => x.StartedUtc);
        });
        b.Entity<StatusEntry>(e =>
        {
            e.Property(x => x.ReportType).HasConversion<string>().HasMaxLength(10);
            e.Property(x => x.SiteName).HasMaxLength(100);
            e.Property(x => x.DispatcherName).HasMaxLength(100);
            e.Property(x => x.DispatcherLabel).HasMaxLength(20);
            e.HasOne(x => x.Incident).WithMany().HasForeignKey(x => x.IncidentId).OnDelete(DeleteBehavior.Restrict);
            e.HasOne(x => x.Site).WithMany().HasForeignKey(x => x.SiteId).OnDelete(DeleteBehavior.Restrict);
            e.HasIndex(x => new { x.IncidentId, x.SiteId, x.SubmittedUtc });
        });
        b.Entity<AuditEntry>(e =>
        {
            e.Property(x => x.Actor).HasMaxLength(100);
            e.Property(x => x.Action).HasMaxLength(100);
            e.Property(x => x.Details).HasMaxLength(1000);
            e.HasIndex(x => x.AtUtc);
        });
        b.Entity<SiteTriage>(e =>
        {
            e.Property(x => x.AssignedTo).HasMaxLength(50);
            e.Property(x => x.AssignedIndividual).HasMaxLength(100);
            e.Property(x => x.Notes).HasMaxLength(4000);
            e.HasIndex(x => new { x.IncidentId, x.SiteId }).IsUnique();
        });
    }

    // Reports are append-only: once saved, an entry can never be changed or removed.
    public override int SaveChanges(bool acceptAllChangesOnSuccess)
    {
        GuardAppendOnly();
        return base.SaveChanges(acceptAllChangesOnSuccess);
    }

    public override Task<int> SaveChangesAsync(bool acceptAllChangesOnSuccess, CancellationToken cancellationToken = default)
    {
        GuardAppendOnly();
        return base.SaveChangesAsync(acceptAllChangesOnSuccess, cancellationToken);
    }

    private void GuardAppendOnly()
    {
        if (ChangeTracker.Entries<StatusEntry>().Any(e => e.State is EntityState.Modified or EntityState.Deleted))
            throw new InvalidOperationException("Status entries are append-only and cannot be changed or deleted.");
        if (ChangeTracker.Entries<AuditEntry>().Any(e => e.State is EntityState.Modified or EntityState.Deleted))
            throw new InvalidOperationException("The audit trail is append-only and cannot be changed or deleted.");
    }
}
