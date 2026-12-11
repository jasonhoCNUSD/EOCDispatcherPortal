# Step 1: Set up your computer

Once per computer. About 10 minutes, mostly waiting.

## Do this

1. Open **Visual Studio Code**, choose **File, Open Folder...**, and open `C:\CNUSDCode\project-template`.
   (No such folder yet? See [A brand-new computer](#a-brand-new-computer) below.)
2. Open the terminal: **Terminal, New Terminal**.
3. Type this and press Enter:

   ```powershell
   .\1-Setup-Computer.ps1
   ```

4. Answer the question ("What kind of computer is this?"). Pick **A developer PC** unless you were told otherwise.

It checks what is already installed and adds only what is missing: Git, the GitHub CLI, the .NET SDK, VS Code and its
extensions. A browser window may open once so you can sign in to GitHub. Click **Authorize**.

**Success:** it says `This computer is set up.` If it says to open a new window, do that and run it again.

You can run it as often as you like. It never repeats finished work.

**Next:** [Step 2: start or pick up a project](2-start-project.md).

## What kind of computer is this?

| Kind | What it is for | What the wizard does |
|---|---|---|
| **Developer PC** | Writing and testing the app (most people) | Installs the tools above |
| **Test / build server** | Builds the release package | Tells you to run `server\Initialize-IisBuildServer.ps1` as Administrator, then run the wizard again and pick *Developer PC* |
| **Staging or Production server** | Only runs the app from a package | Tells you there is nothing to install. No Git, GitHub or SDK belongs on these servers. See [Step 4](4-package-and-release.md#installing-on-staging-or-production) |

## A brand-new computer

Git is needed before anything else, because the wizard lives in a Git repository. In PowerShell:

```powershell
winget install --id Git.Git -e --source winget --accept-package-agreements --accept-source-agreements
```

Close PowerShell and open a new window, then:

```powershell
git config --global http.sslBackend schannel
git clone https://github.com/jasonhoCNUSD/project-template.git C:\CNUSDCode\project-template
cd C:\CNUSDCode\project-template
.\1-Setup-Computer.ps1
```

The `sslBackend` line is the CNUSD network fix; without it cloning fails with
`SSL certificate problem: self-signed certificate in certificate chain`.

You also need to be a collaborator on the repositories. Send your GitHub username to the repository owner and ask to be added
(repo, Settings, Collaborators). Nothing can be cloned until that is done.

## If something goes wrong

| You see | Do this |
|---|---|
| `running scripts is disabled on this system` | Run `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`, then run the wizard again |
| `winget` not found | Install **App Installer** from the Microsoft Store, then run the wizard again |
| `git`, `gh`, `dotnet` or `code` "not recognized" right after installing | Close the terminal, open a new one, run the wizard again |
| `Repository not found`, `403` or `404` | You are not a collaborator yet, or you are signed in to the wrong GitHub account |

More: [TROUBLESHOOTING.md](TROUBLESHOOTING.md). Want to run one piece by hand? [ADVANCED.md](ADVANCED.md).
