## Unreleased
- Dashboard tabs: All, Unassigned and one tab per team, each with a count and a red number for urgent or immediate schools. Clicking a tab filters the list in place without reloading the page.
- Dashboard views: Compact (one line per school: status, name, assignment, warning flags, time) is now the default; clicking a line opens the full report, triage and earlier reports; Detailed shows everything. The tab and view last used are remembered when the dashboard is opened again.
- Dashboard Full screen (button or the F key): hides the header and footer so a projector shows as much as possible; compact rows run in several columns.
- Dashboard pop-out windows: Not heard from (grouped by zone) and Heard from (latest status per school, most severe first). Both update by themselves, and the counts on the dashboard buttons follow along.
- New admin pages at /Admin (not linked from anywhere). They ask for your name first, with no password, and every change is recorded in an audit trail page with that name.
- Admin: add, rename, move to another zone, and hide or show schools and sites (they cannot be deleted; a hidden school's reports stay on the dashboard). Dispatchers see changes on their next page load.
- Admin: rename, close and reopen incidents. Closing means the next report starts a new incident; only the newest incident can be reopened, and a reopened incident takes reports again even days later.
- The header shows the white CNUSD logo, which reads better on the dark blue header.
- Navigation: the top navigation links are gone. The form has a menu icon at the top right that opens a Dashboard link; the dashboard (still at /Dashboard) shows no menu and no link back to the form, so jumping to the form means typing its address (the per-row Update button is the one exception).
- Dispatcher checklist: a show/hide panel on the form lists the dispatcher's schools with tick boxes and a notes box. It is private to that browser, survives a refresh or an accidental close, ticks a school automatically after its report is submitted, and the Clear list button empties it (it also empties itself after 24 hours). Each school has its own note box, general notes sit at the bottom, and Pop out opens the checklist in its own small window that stays in step with the form page.
- New dispatcher form: a dispatcher sets up once (name, Dispatcher 1-5, zones) and the school list shows only those zones. The injury, trapped and evacuation follow-up questions appear only when the answer calls for them.
- Reports are saved as Initial or Update automatically, never edited, and a school's last report can be copied into a new one.
- New live dashboard: one row per school with its latest report and an automatic status (Immediate, Urgent, Delayed, No Action), earlier reports behind a chevron, new reports appearing by themselves, and a "new submission received" notice instead of the list jumping when someone is scrolled down.
- Dashboard filters (assigned team, status) and sorting (time submitted, status); triage team, person and notes can be added to a school.
- Incidents: reports group by day automatically; a new incident starts after 2 days of silence (closing and reopening by an admin comes with the admin pages).

