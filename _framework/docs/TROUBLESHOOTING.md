# Troubleshooting EOCDispatcherPortal

Start with two questions: *am I in the project folder?* (`cd C:\CNUSDCode\EOCDispatcherPortal`) and *am I on the right branch?* (`git branch --show-current`).
The five wizards print the cause in red and say what to do next; this page covers what they cannot fix themselves.

| What you see | What to do |
|---|---|
| `git is not recognized` | Close the window and open a new one (Git was just installed and the old window doesn't know). Still failing: see [Step 1](1-setup-computer.md). |
| `gh is not recognized`, or `gh` says you are not signed in | Close the window and open a new one (the GitHub CLI was just installed). Not installed: run `.\1-Setup-Computer.ps1` (run from C:\CNUSDCode\project-template). Not signed in: a person must run `gh auth login --hostname github.com --git-protocol https --web` in their own terminal (it shows a one-time code, opens github.com, and you approve it with your own GitHub account; Claude Code cannot do this part). Everything except opening pull requests from the terminal works without it. |
| `running scripts is disabled on this system` | `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`, then run the script again. |
| `SSL certificate problem: self-signed certificate in certificate chain` | `git config --global http.sslBackend schannel`, then retry ([Step 1](1-setup-computer.md)). |
| `Repository not found`, or `403` / `404` on a clone | You aren't a collaborator yet, or you're signed in to the wrong GitHub account. Ask the owner to add you (see [Step 1](1-setup-computer.md)). To sign in as someone else, open Control Panel > Credential Manager > Windows Credentials, remove the `git:https://github.com` entry, then retry. |
| `dubious ownership in repository` | The folder was copied or made by another account. Re-download it (below), or run the `git config --global --add safe.directory ...` line Git prints. |
| `winget` not found | Install **App Installer** from the Microsoft Store, then run the script again. |
| `dotnet` or `code` not found right after an install | Close the terminal and open a new one. Then re-run `.\1-Setup-Computer.ps1` (from project-template). |
| `3-Test-Project.ps1` or `verify-setup.ps1` shows `[FAIL]` | Read the red lines above the summary. A failing **Restore** or **Build** is usually a missing .NET SDK (re-run `.\1-Setup-Computer.ps1` (from project-template)) or a half-downloaded repo (re-download it, below). |

### Get the latest code

Everything in your folder matches GitHub exactly after this. **It discards any uncommitted change**, so
only use it if you have nothing to keep, or you've committed or stashed it first.

```powershell
cd C:\CNUSDCode\EOCDispatcherPortal
git fetch --all --prune
git switch <branch>                    # for example main
git reset --hard origin/<branch>       # make every tracked file match GitHub
git clean -fd                          # delete leftover untracked files
```

If you only want to bring in new work, with nothing to throw away, it's just `git pull`. To save your own
edits first: `git stash`, then `git pull`, then `git stash pop`.

Do the same in `C:\CNUSDCode\project-template` and `C:\CNUSDCode\.github` to refresh the shared scripts and rules.

### Start over: download the code again

If the folder is damaged, stuck, or you can't tell what state it's in, replace it with a fresh copy. Anything
you haven't pushed to GitHub is lost, so check first (`git status`, and `git log origin/<branch>..` lists commits
not pushed yet). Close VS Code first, so no file is locked.

```powershell
cd C:\CNUSDCode
Rename-Item EOCDispatcherPortal EOCDispatcherPortal-old        # keep the old folder until the new one works
git clone https://github.com/jasonhoCNUSD/EOCDispatcherPortal.git
cd EOCDispatcherPortal
git switch <branch>                    # if the work you need isn't on the default branch
cd C:\CNUSDCode\project-template
.\2-Start-Project.ps1                  # pick the project; it sets everything up again
```

Your database settings and secrets live outside the folder (in your own `dotnet user-secrets`), so they
survive a re-clone; `2-Start-Project.ps1` checks them and asks for anything missing. When the new
copy works, delete `EOCDispatcherPortal-old`. Never copy individual files from the old folder into the new one
to "fix" it: a half-copied folder is how branches and files end up mismatched.

