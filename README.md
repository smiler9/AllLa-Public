# All La Public

[한국어 안내](README.ko.md)

All La Public 1.0.0 is a macOS workspace for terminal projects. On first launch, choose this Mac's local-history flow, an encrypted transfer from another Mac, or a new workspace. Add groups and projects in the sidebar, connect a folder, and open a local shell from that folder.

## Download and install

Apple Silicon Macs running macOS 14 or later can download the ZIP or DMG attached to [AllLa-Public v1.0.0](https://github.com/smiler9/AllLa-Public/releases/tag/v1.0.0). The ZIP contains the app and `Install.command`; the DMG is for dragging the app to a folder you choose. Before opening either file, compare its SHA-256 digest with the matching line in `SHA256SUMS`:

    shasum -a 256 All-La-Public-1.0.0-macos-arm64.zip

The app is ad-hoc signed and is not notarized by Apple. Gatekeeper may require a deliberate user decision in System Settings. Do not disable Gatekeeper or use a permission-bypass command. An update is installed by downloading a new release, quitting the app, moving the old copy aside yourself, then installing the new copy. To remove the app, move `All La Public.app` to the Trash. Its local workspace data remains until you remove it separately from Application Support.

## Build

Use macOS 14 or later, Xcode 16 or later, and Swift 6. Run these commands in the source directory.

    ./prepare.sh
    swift test
    ./build.sh
    open ".build/All La Public.app"

The build includes SwiftTerm source and locally signs the app. `Install.command` copies a verified build to `~/Applications` only when no existing app is present; it never replaces an app.

## Projects, appearance, and terminals

Creating a group or connecting a folder does not move files. Settings let you choose System, Light, or Dark appearance and a terminal font size. They are stored with the workspace under the app's Application Support directory. In Settings, use Organization and members to create an organization, then add a named member, its Lead, PL, or Member role, and an optional project. The sidebar shows the member's display name and role; selecting it opens its dedicated terminal, or focuses the same terminal when it is already open.

The Settings sheet starts with two Codex and two Claude profiles. Each profile has its own application-managed directory. For Codex, the launch plan sets `CODEX_HOME` to that directory and passes `cli_auth_credentials_store="file"`, so a future manual login writes its file credential store there. The app does not copy credentials, alter a user's existing CLI configuration, sign in, or switch accounts.

Choose a profile before opening a new terminal. Codex profiles start `codex` with on-request approval by default and do not pass a sandbox override. Full access sends `--ask-for-approval never` and `--sandbox danger-full-access` only after the user selects it for that new terminal. The selected Full access setting persists for that profile and is shown beside the profile before every new terminal opens; it applies to each new terminal until you change the profile's Permission setting back to On request in Settings. Claude profiles use `CLAUDE_CONFIG_DIR` and receive no permission-elevation argument. CLI releases can change their arguments or supported environment variables. If the chosen executable is unavailable, or a saved dedicated-profile ID is unknown, the app keeps the selected project and does not replace it with a shell.

A running terminal keeps its process and profile. Change the profile after closing that terminal. Local history and resume are available only with the default, non-profiled Codex connection. Dedicated profiles never read or resume the default Codex history database.

For agy, use the help button in the app and run the sign-in command shown by an installed agy tool yourself. All La Public does not start login, copy credentials, or switch accounts.

## Local Codex history

History lookup is off until you allow it. At first consent, the app lists up to 400 recent active metadata records from the default local Codex database. Project lookup is separate and lists up to 400 records whose working folder is that project folder or a descendant. Select individual conversations to keep their metadata. Unselected conversations are not kept in the project. Resume continues a selected conversation with the separately installed Codex CLI. A summary is text you write for a new terminal: use Copy summary in the handoff detail, then paste it into that new terminal. Turning access off or changing projects clears the displayed list. The lookup is read-only and can stop working if the local CLI database changes.

## Transfer between Macs

The encrypted transfer is limited to 10 MiB and uses PBKDF2-HMAC-SHA256 through CommonCrypto and AES-GCM. It contains appearance and font-size settings, favorites, organizations, members and roles, group and project names, folder hints, and selected handoff IDs with titles and summaries you wrote. Do not place sensitive information in titles or summaries. It excludes credentials, authentication stores, conversation bodies, absolute paths, consent, permission choices, and profile directories. A receiving Mac requires the password and reconnects only an existing direct child of a folder you choose. You can reopen the transfer screen with Start and import in the sidebar. Failed decryption or saving leaves the current workspace unchanged. Re-importing the same project keeps its local name, folder path, profile, and existing summaries; it adds only missing handoffs, excludes dedicated profiles, and applies the incoming appearance and font-size settings. All La Public backups do not directly interoperate with private All La data.

## Source, privacy, and licensing

The public review source contains application code, its tests, build scripts, and the SwiftTerm source required to build. Build products, local settings, profile directories, conversation databases, private folders, and account material are excluded.

SwiftTerm v1.99.6 remains under its [upstream license](THIRD_PARTY/SwiftTerm-LICENSE.txt). Copyright and third-party notices must remain with a source distribution. This review copy makes two privacy-only normalizations to upstream SwiftTerm examples: DEBUG dumps remain off unless `SWIFTTERM_DEBUG_DUMP_DIRECTORY` is explicitly set, and an OSC 7 comment uses a non-user path. No redistribution license has been assigned to the first-party All La Public code yet.
