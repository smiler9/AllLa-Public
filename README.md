# All La Public

[한국어 안내](README.ko.md)

All La Public is a macOS workspace for terminal projects. Add groups and projects in the sidebar, connect a folder, and open a local shell from that folder. This is a public source review build. It is not an installer or a hosted service.

## Build

Use macOS 14 or later, Xcode 16 or later, and Swift 6. Run these commands in the source directory.

    ./prepare.sh
    swift test
    ./build.sh
    open ".build/All La Public.app"

The build includes SwiftTerm source and locally signs the app. It does not create a notarized installer.

## Projects, appearance, and terminals

Creating a group or connecting a folder does not move files. Settings let you choose System, Light, or Dark appearance and a terminal font size. They are stored with the workspace under the app's Application Support directory.

The Settings sheet starts with two Codex and two Claude profiles. Each profile has its own application-managed directory. For Codex, the launch plan sets `CODEX_HOME` to that directory and passes `cli_auth_credentials_store="file"`, so a future manual login writes its file credential store there. The app does not copy credentials, alter a user's existing CLI configuration, sign in, or switch accounts.

Choose a profile before opening a new terminal. Codex profiles start `codex` with on-request approval by default and do not pass a sandbox override. Full access sends `--ask-for-approval never` and `--sandbox danger-full-access` only after the user selects it for that new terminal. The selected Full access setting persists for that profile and is shown beside the profile before every new terminal opens; it applies to each new terminal until you change the profile's Permission setting back to On request in Settings. Claude profiles use `CLAUDE_CONFIG_DIR` and receive no permission-elevation argument. CLI releases can change their arguments or supported environment variables. If the chosen executable is unavailable, or a saved dedicated-profile ID is unknown, the app keeps the selected project and does not replace it with a shell.

A running terminal keeps its process and profile. Change the profile after closing that terminal. Local history and resume are available only with the default, non-profiled Codex connection. Dedicated profiles never read or resume the default Codex history database.

For agy, use the help button in the app and run the sign-in command shown by an installed agy tool yourself. All La Public does not start login, copy credentials, or switch accounts.

## Local Codex history

History lookup is off until you allow it for the selected project. When enabled, the app reads local Codex thread metadata whose working directory is that folder or a descendant. Turning it off or changing projects clears the displayed list. The lookup is read-only and can stop working if the local CLI database changes. Resuming a conversation starts the separately installed Codex CLI and may contact its provider under that CLI's configuration.

## Source, privacy, and licensing

The public review source contains application code, its tests, build scripts, and the SwiftTerm source required to build. Build products, local settings, profile directories, conversation databases, private folders, and account material are excluded.

SwiftTerm v1.99.6 remains under its [upstream license](THIRD_PARTY/SwiftTerm-LICENSE.txt). Copyright and third-party notices must remain with a source distribution. This review copy makes two privacy-only normalizations to upstream SwiftTerm examples: DEBUG dumps remain off unless `SWIFTTERM_DEBUG_DUMP_DIRECTORY` is explicitly set, and an OSC 7 comment uses a non-user path. No redistribution license has been assigned to the first-party All La Public code yet.
