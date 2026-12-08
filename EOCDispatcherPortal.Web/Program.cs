using Serilog;
var builder = WebApplication.CreateBuilder(args);
// Logging comes from the Serilog section of appsettings (file path per environment - see _framework/docs/CONFIGURATION.md).
builder.Services.AddSerilog((services, configuration) => configuration.ReadFrom.Configuration(builder.Configuration));

// Add services to the container.
builder.Services.AddRazorPages();

var app = builder.Build();
// HTTPS ends at the load balancer; this app serves plain HTTP only (POLICY.md section 8).
// Don't add UseHttpsRedirection or UseHsts, or Kestrel/IIS certificates.

// Configure the HTTP request pipeline.
if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Error");
}

app.UseRouting();

app.UseAuthorization();

app.MapStaticAssets();
app.MapRazorPages()
   .WithStaticAssets();

// Anonymous liveness check used by _framework\deploy\Install-Release.ps1 after each install
// (apps.<key>.healthPath in _framework\deploy\app-manifest.json). Keep it anonymous and cheap.
app.MapGet("/health", () => "Healthy").AllowAnonymous();

app.Run();
