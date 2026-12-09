using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

#pragma warning disable CA1814 // Prefer jagged arrays over multidimensional

namespace EOCDispatcherPortal.Web.Data.Migrations
{
    /// <inheritdoc />
    public partial class InitialCreate : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "Incidents",
                columns: table => new
                {
                    Id = table.Column<int>(type: "INTEGER", nullable: false)
                        .Annotation("Sqlite:Autoincrement", true),
                    Name = table.Column<string>(type: "TEXT", maxLength: 200, nullable: false),
                    StartedUtc = table.Column<DateTime>(type: "TEXT", nullable: false),
                    LastEntryUtc = table.Column<DateTime>(type: "TEXT", nullable: false),
                    ClosedUtc = table.Column<DateTime>(type: "TEXT", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Incidents", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "Sites",
                columns: table => new
                {
                    Id = table.Column<int>(type: "INTEGER", nullable: false)
                        .Annotation("Sqlite:Autoincrement", true),
                    Name = table.Column<string>(type: "TEXT", maxLength: 100, nullable: false),
                    Zone = table.Column<int>(type: "INTEGER", nullable: false),
                    IsActive = table.Column<bool>(type: "INTEGER", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Sites", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "Triage",
                columns: table => new
                {
                    Id = table.Column<int>(type: "INTEGER", nullable: false)
                        .Annotation("Sqlite:Autoincrement", true),
                    IncidentId = table.Column<int>(type: "INTEGER", nullable: false),
                    SiteId = table.Column<int>(type: "INTEGER", nullable: false),
                    AssignedTo = table.Column<string>(type: "TEXT", maxLength: 50, nullable: true),
                    AssignedIndividual = table.Column<string>(type: "TEXT", maxLength: 100, nullable: true),
                    Notes = table.Column<string>(type: "TEXT", maxLength: 4000, nullable: true),
                    UpdatedUtc = table.Column<DateTime>(type: "TEXT", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Triage", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "Entries",
                columns: table => new
                {
                    Id = table.Column<int>(type: "INTEGER", nullable: false)
                        .Annotation("Sqlite:Autoincrement", true),
                    IncidentId = table.Column<int>(type: "INTEGER", nullable: false),
                    SiteId = table.Column<int>(type: "INTEGER", nullable: false),
                    SiteName = table.Column<string>(type: "TEXT", maxLength: 100, nullable: false),
                    Zone = table.Column<int>(type: "INTEGER", nullable: false),
                    SubmittedUtc = table.Column<DateTime>(type: "TEXT", nullable: false),
                    DispatcherName = table.Column<string>(type: "TEXT", maxLength: 100, nullable: false),
                    Seat = table.Column<int>(type: "INTEGER", nullable: false),
                    DispatcherLabel = table.Column<string>(type: "TEXT", maxLength: 20, nullable: false),
                    ReportType = table.Column<string>(type: "TEXT", maxLength: 10, nullable: false),
                    PeopleOnSite = table.Column<string>(type: "TEXT", nullable: true),
                    MajorInjuries = table.Column<bool>(type: "INTEGER", nullable: true),
                    InjuryDetails = table.Column<string>(type: "TEXT", nullable: true),
                    Trapped = table.Column<bool>(type: "INTEGER", nullable: true),
                    TrappedLocation = table.Column<string>(type: "TEXT", nullable: true),
                    CanRemainOnSite = table.Column<bool>(type: "INTEGER", nullable: true),
                    EvacuationLocation = table.Column<string>(type: "TEXT", nullable: true),
                    MajorPropertyDamage = table.Column<bool>(type: "INTEGER", nullable: true),
                    DispatchNotes = table.Column<string>(type: "TEXT", nullable: true),
                    UnmetNeeds = table.Column<string>(type: "TEXT", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Entries", x => x.Id);
                    table.ForeignKey(
                        name: "FK_Entries_Incidents_IncidentId",
                        column: x => x.IncidentId,
                        principalTable: "Incidents",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_Entries_Sites_SiteId",
                        column: x => x.SiteId,
                        principalTable: "Sites",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.InsertData(
                table: "Sites",
                columns: new[] { "Id", "IsActive", "Name", "Zone" },
                values: new object[,]
                {
                    { 1, true, "Auburndale", 1 },
                    { 2, true, "Centennial", 1 },
                    { 3, true, "Corona Ranch", 1 },
                    { 4, true, "Garretson", 1 },
                    { 5, true, "Lincoln", 1 },
                    { 6, true, "McKinley", 1 },
                    { 7, true, "Orange El", 1 },
                    { 8, true, "Parkridge", 1 },
                    { 9, true, "Stallings", 1 },
                    { 10, true, "Washington", 1 },
                    { 11, true, "Wilson", 1 },
                    { 12, true, "Victress Bower", 1 },
                    { 13, true, "Chavez", 2 },
                    { 14, true, "CNS", 2 },
                    { 15, true, "Corona High", 2 },
                    { 16, true, "Jefferson", 2 },
                    { 17, true, "Maintenance", 2 },
                    { 18, true, "Orange Grove", 2 },
                    { 19, true, "Prado View", 2 },
                    { 20, true, "Raney", 2 },
                    { 21, true, "Stud Svcs Annex", 2 },
                    { 22, true, "Transportation", 2 },
                    { 23, true, "Vicentia", 2 },
                    { 24, true, "Adams", 3 },
                    { 25, true, "Adult Ed", 3 },
                    { 26, true, "Anthony", 3 },
                    { 27, true, "AOI", 3 },
                    { 28, true, "Coronita", 3 },
                    { 29, true, "Eisenhower", 3 },
                    { 30, true, "Foothill", 3 },
                    { 31, true, "Franklin", 3 },
                    { 32, true, "Citrus Hills", 3 },
                    { 33, true, "Corona Fundamental", 3 },
                    { 34, true, "Parent Center", 3 },
                    { 35, true, "Pollard", 3 },
                    { 36, true, "Santiago", 3 },
                    { 37, true, "El Cerrito", 4 },
                    { 38, true, "Highland", 4 },
                    { 39, true, "Home Gardens", 4 },
                    { 40, true, "JFK", 4 },
                    { 41, true, "Norco El", 4 },
                    { 42, true, "Norco Int.", 4 },
                    { 43, true, "Norco High", 4 },
                    { 44, true, "Sierra Vista", 4 },
                    { 45, true, "Temescal Valley", 4 },
                    { 46, true, "Todd", 4 },
                    { 47, true, "Barton", 5 },
                    { 48, true, "District Office", 5 },
                    { 49, true, "Eastvale", 5 },
                    { 50, true, "Harada", 5 },
                    { 51, true, "Parks", 5 },
                    { 52, true, "Reagan", 5 },
                    { 53, true, "Ramirez", 5 },
                    { 54, true, "Riverview", 5 },
                    { 55, true, "River Heights", 5 },
                    { 56, true, "Rondo", 5 },
                    { 57, true, "Roosevelt", 5 },
                    { 58, true, "Vandermolen", 5 }
                });

            migrationBuilder.CreateIndex(
                name: "IX_Entries_IncidentId_SiteId_SubmittedUtc",
                table: "Entries",
                columns: new[] { "IncidentId", "SiteId", "SubmittedUtc" });

            migrationBuilder.CreateIndex(
                name: "IX_Entries_SiteId",
                table: "Entries",
                column: "SiteId");

            migrationBuilder.CreateIndex(
                name: "IX_Incidents_StartedUtc",
                table: "Incidents",
                column: "StartedUtc");

            migrationBuilder.CreateIndex(
                name: "IX_Triage_IncidentId_SiteId",
                table: "Triage",
                columns: new[] { "IncidentId", "SiteId" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "Entries");

            migrationBuilder.DropTable(
                name: "Triage");

            migrationBuilder.DropTable(
                name: "Incidents");

            migrationBuilder.DropTable(
                name: "Sites");
        }
    }
}
