# Step 2: Start a new project, or pick up an existing one

Use this every time you begin working, for a new app or an old one.

## Do this

In the VS Code terminal, inside `C:\CNUSDCode\project-template`:

```powershell
.\2-Start-Project.ps1
```

It shows every project in the GitHub account as a numbered list. Type a number and press Enter.

### To start a NEW project (pick 1)

It asks for a name and one sentence about the app, then does the rest: builds the project, creates the **private** GitHub
repository, publishes it, makes `main` require a pull request for every change, and sets up your computer for it.

- **Name:** PascalCase, letters and digits only, no spaces: `OutageNotices`. Short, about the app, not the technology.
- **Success:** it says `<Name> is created and published.` and opens the project in VS Code.
- **Then:** in the Claude Code panel, ask Claude to fill in the `[bracketed]` placeholders in `CLAUDE.md`, then fill in
  `_framework\docs\FIRST-PROMPT.md` and give it to Claude. That file shows what a good first prompt looks like.

### To pick up an EXISTING project (pick its number)

It downloads the project if this computer does not have it, brings `main` up to date, and sets up the computer for it (your
settings, secrets, development database, and a baseline test report) if that has not been done. It then asks
**"What are you about to change?"** and creates your working branch, so `main` is never touched directly.

- **Success:** it says `<Name> is ready on this computer.`
- **Then:** in VS Code, open the Claude Code panel and describe the change in plain English.

Run it again whenever you come back to a project. It skips what is done. To repeat the full setup, run
`.\2-Start-Project.ps1 -Reset`.

## Things only a person can do

- **Sign in to GitHub** (a browser window opens once per computer).
- **Get added as a collaborator** if the project does not appear or will not download.
- **Secrets** (passwords, keys) come from the IT Password Safe. The setup asks for them and keeps them in your own
  secure store, never in a file or a chat. You only need them to run the app against real systems, not to run the tests.

## If something goes wrong

| You see | Do this |
|---|---|
| The project is not in the list | You are not added to the repository yet. Ask the owner |
| `could not create the repository` | Only the account owner can create repositories. Ask them to create an empty private repo with your project name, then follow the message it prints |
| "could not protect main automatically" | The account's plan may not offer branch rules. Tell the framework owner, and write `main is not protected yet` at the top of the project's `CLAUDE.md` |
| Setup stopped part-way | Fix what the red text says and run the wizard again. It continues where it stopped |

More: [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

**Previous:** [Step 1](1-setup-computer.md). **Next:** make the change with Claude Code, then [Step 3: test and validate](3-test-and-validate.md).
