using EOCDispatcherPortal.Web.Data;
using EOCDispatcherPortal.Web.Hubs;
using EOCDispatcherPortal.Web.Services;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;
using Serilog;

var builder = WebApplication.CreateBuilder(args);
// Logging comes from the Serilog section of appsettings (file path per environment - see _framework/docs/CONFIGURATION.md).
builder.Services.AddSerilog((services, configuration) => configuration.ReadFrom.Configuration(builder.Configuration));

builder.Services.AddRazorPages(o => o.Conventions.AddFolderApplicationModelConvention("/Admin", m => m.Filters.Add(new AdminGateFilter())));
builder.Services.AddSignalR();
builder.Services.AddHttpContextAccessor();
builder.Services.AddSingleton(TimeProvider.System);
builder.Services.Configure<EocOptions>(builder.Configuration.GetSection(EocOptions.SectionName));

// The app's own SQLite database (an Approved Exception to the SQL Server standard - see CLAUDE.md).
var databasePath = builder.Configuration["Eoc:DatabasePath"];
if (string.IsNullOrWhiteSpace(databasePath) || databasePath == "__ENV__")
    throw new InvalidOperationException("Eoc:DatabasePath is not set for this environment.");
var connectionString = new SqliteConnectionStringBuilder { DataSource = databasePath }.ToString();
builder.Services.AddDbContext<EocDbContext>(o => o.UseSqlite(connectionString));
builder.Services.AddScoped<IncidentService>();
builder.Services.AddScoped<StatusEvaluator>();
builder.Services.AddScoped<AuditService>();
builder.Services.AddScoped<DashboardService>();
builder.Services.AddScoped<EntryService>();

var app = builder.Build();
// HTTPS ends at the load balancer; this app serves plain HTTP only (POLICY.md section 8).
// Don't add UseHttpsRedirection or UseHsts, or Kestrel/IIS certificates.

// SQLite has no separate server for an installer to run migrations against, so the app creates its
// folder and applies its own migrations on start (recorded as an Approved Exception in CLAUDE.md).
var dataFile = new SqliteConnectionStringBuilder(connectionString).DataSource;
if (!string.IsNullOrEmpty(dataFile) && Path.GetDirectoryName(Path.GetFullPath(dataFile)) is { } dataDir)
    Directory.CreateDirectory(dataDir);
using (var scope = app.Services.CreateScope())
    scope.ServiceProvider.GetRequiredService<EocDbContext>().Database.Migrate();

if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Error");
}

app.UseRouting();

app.UseAuthorization();

app.MapStaticAssets();
app.MapRazorPages()
   .WithStaticAssets();
app.MapHub<DashboardHub>("/hubs/dashboard");

// Anonymous liveness check used by _framework\deploy\Install-Release.ps1 after each install
// (apps.<key>.healthPath in _framework\deploy\app-manifest.json). Keep it anonymous and cheap.
app.MapGet("/health", () => "Healthy").AllowAnonymous();

app.Run();
