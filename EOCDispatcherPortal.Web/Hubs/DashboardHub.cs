using Microsoft.AspNetCore.SignalR;

namespace EOCDispatcherPortal.Web.Hubs;

/// <summary>Pushes "EntryAdded" to every open dashboard when a report is saved. Clients only listen.</summary>
public class DashboardHub : Hub;
