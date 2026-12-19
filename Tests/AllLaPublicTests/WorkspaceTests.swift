import SQLite3
import XCTest

@testable import AllLaPublic

final class WorkspaceTests: XCTestCase {
  private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    addTeardownBlock { try FileManager.default.removeItem(at: url) }
    return url
  }
  func testPreserveChildrenAndSeparateSessions() async throws {
    let url = try folder()
    try await MainActor.run {
      let s = WorkspaceStore(root: url)
      XCTAssertTrue(s.groups.isEmpty)
      s.addGroup("Group")
      let id = try XCTUnwrap(s.groups.first?.id)
      s.addProject("One", group: id)
      let p = try XCTUnwrap(s.selectedProject)
      let first = s.session(p)
      s.setFolder(url)
      s.addProject("Two", group: id)
      let q = try XCTUnwrap(s.selectedProject)
      XCTAssertFalse(first === s.session(q))
      s.select(p)
      XCTAssertTrue(first === s.session(p))
      s.rename(p, to: "New")
      s.remove(id)
      XCTAssertEqual(s.groups.first?.unassigned, true)
      XCTAssertEqual(s.groups.first?.projects.count, 2)
      s.remove(q)
      let saved = WorkspaceStore(root: url)
      XCTAssertEqual(saved.groups.first?.projects.first?.name, "New")
      XCTAssertEqual(saved.groups.first?.projects.count, 1)
      XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }
  }
  func testNeverOverwriteCorruptWorkspace() async throws {
    let root = try folder()
    let file = root.appendingPathComponent("workspace.json")
    let original = Data("invalid".utf8)
    try original.write(to: file)
    await MainActor.run {
      let store = WorkspaceStore(root: root)
      XCTAssertNotNil(store.issue)
      store.addGroup("Test")
      XCTAssertTrue(store.groups.isEmpty)
      XCTAssertNotNil(store.issue)
    }
    XCTAssertEqual(try Data(contentsOf: file), original)
  }
  private func sampleDatabase(in root: URL) throws -> URL {
    let dbURL = root.appendingPathComponent("sample.sqlite")
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
    defer { sqlite3_close(db) }
    let sql = """
      CREATE TABLE threads(id TEXT,name TEXT,title TEXT,cwd TEXT,archived INTEGER,updated_at INTEGER,updated_at_ms INTEGER);
      INSERT INTO threads VALUES
      ('\(UUID())','wanted','','/tmp/Example/Docs',0,1,NULL),
      ('\(UUID())','other','','/tmp/Example-copy',0,2,NULL),
      ('\(UUID())','archive','','/tmp/Example',1,3,NULL),
      ('not an id','bad','','/tmp/Example',0,4,NULL);
      """
    XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    return dbURL
  }
  func testSaveFailureRestoresWorkspaceAndClearsHistory() async throws {
    let root = try folder()
    let dbURL = try sampleDatabase(in: root)
    let workspace = root.appendingPathComponent("workspace")
    let offline = root.appendingPathComponent("offline")
    try await MainActor.run {
      let initial = WorkspaceStore(root: workspace, database: dbURL)
      initial.addGroup("Group")
      let group = try XCTUnwrap(initial.groups.first?.id)
      initial.addProject("Docs", group: group)
      let id = try XCTUnwrap(initial.selectedProject)
      initial.setFolder(URL(fileURLWithPath: "/tmp/Example"))
      let store = WorkspaceStore(root: workspace, database: dbURL)
      store.select(id)
      store.historyConsent = true
      XCTAssertEqual(store.history.count, 1)

      // A missing parent forces an atomic write failure even under elevated permissions.
      try FileManager.default.moveItem(at: workspace, to: offline)
      store.rename(id, to: "Unsaved")
      XCTAssertNotNil(store.issue)
      XCTAssertEqual(store.groups, initial.groups)
      XCTAssertEqual(store.selectedProject, id)
      XCTAssertFalse(store.historyConsent)
      XCTAssertTrue(store.history.isEmpty)
      store.addProject("Unsaved", group: group)
      XCTAssertNil(store.selectedProject)
      XCTAssertEqual(store.groups, initial.groups)
      store.remove(group)
      XCTAssertEqual(store.groups, initial.groups)

      try FileManager.default.moveItem(at: offline, to: workspace)
      XCTAssertEqual(WorkspaceStore(root: workspace, database: dbURL).groups, initial.groups)
      store.rename(id, to: "Saved")
      XCTAssertNil(store.issue)
      let saved = WorkspaceStore(root: workspace, database: dbURL)
      XCTAssertEqual(saved.groups.first?.projects.first?.name, "Saved")
      try FileManager.default.moveItem(at: workspace, to: offline)
      store.remove(id)
      XCTAssertNotNil(store.issue)
      XCTAssertEqual(store.groups, saved.groups)
    }
  }
  func testOptInFilteringAndRevocation() async throws {
    let root = try folder()
    let dbURL = try sampleDatabase(in: root)
    try await MainActor.run {
      let store = WorkspaceStore(root: root, database: dbURL)
      store.addGroup("Test")
      let g = try XCTUnwrap(store.groups.first?.id)
      store.addProject("Docs", group: g)
      store.setFolder(URL(fileURLWithPath: "/tmp/Example"))
      store.loadHistory()
      XCTAssertFalse(store.historyConsent)
      XCTAssertTrue(store.history.isEmpty)
      store.historyConsent = true
      XCTAssertEqual(store.history.map(\.title), ["wanted"])
      store.historyConsent = false
      XCTAssertTrue(store.history.isEmpty)
      store.historyConsent = true
      store.addProject("Next", group: g)
      XCTAssertFalse(store.historyConsent)
      XCTAssertTrue(store.history.isEmpty)
    }
  }
  func testSymlinkBoundary() throws {
    let root = try folder()
    let inside = root.appendingPathComponent("inside")
    try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
    let link = inside.appendingPathComponent("escape")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
    XCTAssertFalse(CodexHistory.isWithinProject(link.path, project: inside.path))
  }
  func testPreferencesAreIndependentAndRestoreAfterFailedWrite() async throws {
    let root = try folder()
    let offline = root.deletingLastPathComponent().appendingPathComponent("offline-\(UUID())")
    try await MainActor.run {
      let store = WorkspaceStore(root: root)
      store.updatePreferences(appearance: .light, fontSize: 18)
      XCTAssertEqual(store.preferences.appearance, .light)
      XCTAssertEqual(store.preferences.fontSize, 18)
      try FileManager.default.moveItem(at: root, to: offline)
      store.updatePreferences(appearance: .dark, fontSize: 22)
      XCTAssertEqual(store.preferences.appearance, .light)
      XCTAssertEqual(store.preferences.fontSize, 18)
      XCTAssertNotNil(store.issue)
      try FileManager.default.moveItem(at: offline, to: root)
    }
    await MainActor.run {
      let restored = WorkspaceStore(root: root)
      XCTAssertEqual(restored.preferences.appearance, .light)
      XCTAssertEqual(restored.preferences.fontSize, 18)
    }
  }
  func testCorruptPreferencesDoNotLockWorkspace() async throws {
    let root = try folder()
    try Data("bad preferences".utf8).write(to: root.appendingPathComponent("preferences.json"))
    try await MainActor.run {
      let store = WorkspaceStore(root: root)
      XCTAssertFalse(store.preferences.profiles.isEmpty)
      store.addGroup("Still writable")
      XCTAssertEqual(store.groups.count, 1)
    }
  }
  func testDedicatedProfileLaunchPlansAndCredentialFiltering() {
    let codex = TerminalProfile(name: "Codex", agent: .codex)
    XCTAssertEqual(TerminalLaunchPlan.arguments(for: codex), ["-c", "cli_auth_credentials_store=\"file\"", "--ask-for-approval", "on-request"])
    XCTAssertFalse(TerminalLaunchPlan.arguments(for: codex).contains("--sandbox"))
    var full = codex
    full.permission = .fullAccess
    XCTAssertEqual(TerminalLaunchPlan.arguments(for: full), ["-c", "cli_auth_credentials_store=\"file\"", "--ask-for-approval", "never", "--sandbox", "danger-full-access"])
    let claude = TerminalProfile(name: "Claude", agent: .claude, permission: .fullAccess)
    XCTAssertTrue(TerminalLaunchPlan.arguments(for: claude).isEmpty)
    let clean = TerminalLaunchPlan.sanitizedEnvironment([
      "PATH": "/bin", "OPENAI_API_KEY": "hidden", "AUTH_TOKEN": "hidden", "DYLD_TEST": "hidden", "CODEX_THREAD_ID": "hidden"
    ])
    XCTAssertEqual(clean, ["PATH": "/bin"])
  }
  func testDefaultProfilesHaveFixedEnginesAndSeparateDirectories() async throws {
    let root = try folder()
    await MainActor.run {
      let store = WorkspaceStore(root: root)
      XCTAssertEqual(store.profiles.filter { $0.agent == .codex }.count, 2)
      XCTAssertEqual(store.profiles.filter { $0.agent == .claude }.count, 2)
      XCTAssertEqual(Set(store.profiles.map { store.profileDirectory(for: $0) }).count, 4)
    }
  }
  func testLaunchPreflightRejectsUnsafeOrUnavailablePaths() {
    let profile = TerminalProfile(name: "Codex", agent: .codex)
    XCTAssertEqual(TerminalLaunchPlan.failure(profile: profile, resume: UUID().uuidString, executableAvailable: true, profileDirectoryAvailable: true), "dedicated-profile-resume")
    XCTAssertEqual(TerminalLaunchPlan.failure(profile: profile, resume: nil, executableAvailable: false, profileDirectoryAvailable: true), "executable-unavailable")
    XCTAssertEqual(TerminalLaunchPlan.failure(profile: profile, resume: nil, executableAvailable: true, profileDirectoryAvailable: false), "profile-directory-unavailable")
    XCTAssertNil(TerminalLaunchPlan.failure(profile: nil, resume: nil, executableAvailable: false, profileDirectoryAvailable: true))
  }
  func testProfileSwitchClearsConsentAndRefusesHistoryRead() async throws {
    let root = try folder()
    let dbURL = try sampleDatabase(in: root)
    try await MainActor.run {
      let store = WorkspaceStore(root: root, database: dbURL)
      store.addGroup("Group")
      let group = try XCTUnwrap(store.groups.first?.id)
      store.addProject("Project", group: group)
      store.setFolder(URL(fileURLWithPath: "/tmp/Example"))
      store.historyConsent = true
      XCTAssertEqual(store.history.count, 1)
      store.setProfile(try XCTUnwrap(store.profiles.first?.id))
      XCTAssertFalse(store.historyConsent)
      XCTAssertTrue(store.history.isEmpty)
      store.historyConsent = true
      store.loadHistory()
      XCTAssertTrue(store.history.isEmpty)
    }
  }
  func testDefaultProfileIDsSurviveRestartAndUnknownProfileIsRejected() async throws {
    let root = try folder()
    await MainActor.run {
      let first = WorkspaceStore(root: root)
      first.addGroup("Group")
      let group = first.groups[0].id
      first.addProject("Project", group: group)
      let known = first.profiles[0].id
      first.setProfile(known)
      let restarted = WorkspaceStore(root: root)
      XCTAssertEqual(restarted.profiles[0].id, known)
      restarted.select(restarted.groups[0].projects[0].id)
      restarted.setProfile(UUID())
      XCTAssertEqual(restarted.groups[0].projects[0].profileID, known)
      XCTAssertNotNil(restarted.issue)
    }
  }
  func testRestartedUnknownDedicatedProfileBlocksLaunchInsteadOfFallingBackToShell() async throws {
    let root = try folder()
    let unknownProject = Project(name: "Project", folder: root.path, profileID: UUID())
    let group = Group(name: "Group", projects: [unknownProject])
    try JSONEncoder().encode(SavedWorkspace(groups: [group])).write(
      to: root.appendingPathComponent("workspace.json"), options: .atomic)
    try await MainActor.run {
      let restarted = WorkspaceStore(root: root)
      XCTAssertEqual(restarted.groups.first?.projects.first?.profileID, unknownProject.profileID)
      XCTAssertNil(restarted.profileForLaunch(try XCTUnwrap(restarted.groups.first?.projects.first)))
      XCTAssertNotNil(restarted.issue)
      XCTAssertFalse(restarted.historyConsent)
      XCTAssertTrue(restarted.history.isEmpty)
    }
  }
  func testFullAccessIsAnExplicitLaunchChoiceEveryTime() {
    var profile = TerminalProfile(name: "Codex", agent: .codex)
    XCTAssertFalse(TerminalLaunchPlan.arguments(for: profile).contains("danger-full-access"))
    profile.permission = .fullAccess
    let first = TerminalLaunchPlan.arguments(for: profile)
    let second = TerminalLaunchPlan.arguments(for: profile)
    XCTAssertEqual(first, second)
    XCTAssertTrue(first.contains("danger-full-access"))
  }
  func testEncryptedTransferRejectsWrongPasswordAndDoesNotExposePassword() throws {
    let handoff = ConversationHandoff(id: UUID().uuidString, title: "Selected", folderHint: "Project", summary: "Manual note")
    let transfer = TransferWorkspace(groups: [.init(name: "Group", projects: [.init(name: "Project", folderHint: "Project", handoffs: [handoff])])])
    let data = try EncryptedTransfer.seal(transfer, password: "passphrase", salt: Data(repeating: 7, count: 16))
    XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("passphrase"))
    XCTAssertEqual(try EncryptedTransfer.open(data, password: "passphrase"), transfer)
    XCTAssertThrowsError(try EncryptedTransfer.open(data, password: "wrong"))
    XCTAssertThrowsError(try EncryptedTransfer.open(Data("damaged".utf8), password: "passphrase"))
  }
  func testOlderWorkspaceAndPreferencesDecodeWithNewDefaults() throws {
    let oldProject = Data("{\"id\":\"00000000-0000-4000-8000-000000000099\",\"name\":\"Old\"}".utf8)
    XCTAssertEqual(try JSONDecoder().decode(Project.self, from: oldProject).handoffs, [])
    let oldPreferences = Data("{\"appearance\":\"dark\",\"fontSize\":16,\"profiles\":[]}".utf8)
    XCTAssertFalse(try JSONDecoder().decode(PublicPreferences.self, from: oldPreferences).onboardingComplete)
  }
  func testTransferReconnectRequiresExistingDirectChild() async throws {
    let root = try folder(); let storeRoot = try folder(); let child = root.appendingPathComponent("child")
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
    try await MainActor.run {
      let store = WorkspaceStore(root: storeRoot)
      let incoming = TransferWorkspace(groups: [.init(name: "Imported", projects: [.init(name: "Child", folderHint: "child", handoffs: []), .init(name: "Escape", folderHint: "../bad", handoffs: [])])])
      try store.mergeTransfer(incoming, reconnectingUnder: root)
      let projects = try XCTUnwrap(store.groups.first?.projects)
      XCTAssertEqual(projects.first(where: { $0.name == "Child" })?.folder, child.path)
      XCTAssertNil(projects.first(where: { $0.name == "Escape" })?.folder)
    }
  }
  func testFirstRunConversationImportUsesOnlyCheckedMetadataAndSuggestsPathGroups() async throws {
    let root = try folder()
    let dbURL = try sampleDatabase(in: root)
    try await MainActor.run {
      let store = WorkspaceStore(root: root.appendingPathComponent("workspace"), database: dbURL)
      // Reading the list is metadata-only and does not create a project or opt in project history.
      let choices = store.availableCodexConversations()
      XCTAssertEqual(choices.count, 2)
      XCTAssertTrue(store.groups.isEmpty)
      XCTAssertFalse(store.historyConsent)
      let chosen = try XCTUnwrap(choices.first { $0.title == "wanted" })
      store.importConversations([chosen])
      let project = try XCTUnwrap(store.project)
      XCTAssertEqual(project.name, "Docs")
      XCTAssertEqual(project.folder, "/tmp/Example/Docs")
      XCTAssertEqual(project.handoffs.map(\.id), [chosen.id])
      XCTAssertEqual(project.handoffs.first?.title, "wanted")
      XCTAssertFalse(store.historyConsent)
      store.importConversations([chosen])
      XCTAssertEqual(store.groups.flatMap(\.projects).count, 1)
    }
  }
  func testReadAllSkipsArchivedAndInvalidConversationIDs() throws {
    let root = try folder()
    let dbURL = try sampleDatabase(in: root)
    let rows = CodexHistory.readAll(dbURL: dbURL)
    XCTAssertEqual(rows.count, 2)
    XCTAssertTrue(rows.allSatisfy { $0.folder.hasPrefix("/") })
    XCTAssertFalse(rows.contains { $0.title == "archive" || $0.title == "bad" })
  }
  func testTransferKeepsUnassignedAndDoesNotCollapseSameNamedDifferentFolders() async throws {
    let root = try folder(); let storeRoot = try folder(); let other = root.appendingPathComponent("Other")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    try await MainActor.run {
      let store = WorkspaceStore(root: storeRoot)
      store.addGroup("Group")
      let group = try XCTUnwrap(store.groups.first?.id)
      store.addProject("Same", group: group)
      store.setFolder(URL(fileURLWithPath: "/tmp/One"))
      store.setProfile(try XCTUnwrap(store.profiles.first?.id))
      let incoming = TransferWorkspace(groups: [.init(name: "Group", projects: [.init(name: "Same", folderHint: "Other", handoffs: [])])])
      try store.mergeTransfer(incoming, reconnectingUnder: root)
      let projects = try XCTUnwrap(store.groups.first?.projects)
      XCTAssertEqual(projects.count, 2)
      XCTAssertEqual(projects.first(where: { $0.folder == other.path })?.profileID, nil)
      store.remove(group)
      XCTAssertTrue(store.transferData().groups.contains { $0.unassigned })
    }
  }
  func testImportedConversationDoesNotJoinDedicatedProjectAndRequiresFreshLocalConsentToResume() async throws {
    let root = try folder(); let db = try sampleDatabase(in: root)
    try await MainActor.run {
      let store = WorkspaceStore(root: root.appendingPathComponent("workspace"), database: db)
      let row = try XCTUnwrap(store.availableCodexConversations().first { $0.title == "wanted" })
      store.addGroup("Example")
      let group = try XCTUnwrap(store.groups.first?.id)
      store.addProject("Docs", group: group)
      store.setFolder(URL(fileURLWithPath: row.folder))
      store.setProfile(try XCTUnwrap(store.profiles.first?.id))
      store.importConversations([row])
      let imported = try XCTUnwrap(store.project)
      XCTAssertNil(imported.profileID)
      XCTAssertNotEqual(imported.id, store.groups.first?.projects.first?.id)
      let handoff = try XCTUnwrap(imported.handoffs.first)
      XCTAssertNil(store.resumableConversation(handoff, for: imported))
      store.historyConsent = true
      XCTAssertEqual(store.resumableConversation(handoff, for: imported)?.id, row.id)
    }
  }

  func testTransferUsesStableProjectIDsAndRestoresSettingsOnlyWithoutProfiles() async throws {
    let root = try folder()
    let first = UUID(), second = UUID()
    let transfer = TransferWorkspace(
      groups: [.init(name: "Group", projects: [
        .init(id: first, name: "Same", folderHint: "one", handoffs: []),
        .init(id: second, name: "Same", folderHint: "two", handoffs: [])
      ])],
      settings: .init(appearance: .dark, fontSize: 17, organizations: [
        .init(name: "Team", members: [.init(name: "Member", role: .member, projectIDs: [second])])
      ]))
    try await MainActor.run {
      let store = WorkspaceStore(root: root)
      try store.mergeTransfer(transfer)
      let projects = store.groups[0].projects
      XCTAssertEqual(projects.count, 2)
      let member = try XCTUnwrap(store.organizations.first?.members.first)
      XCTAssertEqual(member.projectIDs.count, 1)
      XCTAssertEqual(store.project(member.projectIDs[0])?.folder, nil)
      XCTAssertEqual(store.project(member.projectIDs[0])?.name, "Same")
      XCTAssertEqual(store.preferences.appearance, .dark)
      XCTAssertEqual(store.preferences.fontSize, 17)
      XCTAssertNil(member.profileID)
      let settingsOnly = TransferWorkspace(groups: [], settings: .init(appearance: .light, fontSize: 18, organizations: []))
      try store.mergeTransfer(settingsOnly)
      XCTAssertEqual(store.preferences.appearance, .light)
      XCTAssertEqual(store.groups[0].projects.count, 2)
    }
  }

  func testTransferRejectsUnsafeLimitsBeforeWorkspaceChanges() async throws {
    let root = try folder()
    let invalid = TransferWorkspace(groups: [.init(name: String(repeating: "x", count: 2_001), projects: [])])
    XCTAssertThrowsError(try EncryptedTransfer.validate(invalid))
    try await MainActor.run {
      let store = WorkspaceStore(root: root)
      XCTAssertThrowsError(try store.mergeTransfer(invalid))
      XCTAssertTrue(store.groups.isEmpty)
    }
    XCTAssertThrowsError(try EncryptedTransfer.open(Data(repeating: 1, count: 10 * 1024 * 1024 + 1), password: "x"))
  }

  func testSecondTransferReplacementFailureRestoresBothOriginalFilesAndMemory() async throws {
    let root = try folder()
    try await MainActor.run {
      let seed = WorkspaceStore(root: root)
      seed.addGroup("Saved")
      seed.updatePreferences(appearance: .light)
      let workspaceBefore = try Data(contentsOf: root.appendingPathComponent("workspace.json"))
      let preferencesBefore = try Data(contentsOf: root.appendingPathComponent("preferences.json"))
      var replacements = 0
      let store = WorkspaceStore(root: root, replacer: { stage, destination in
        replacements += 1
        if replacements == 2 { throw CocoaError(.fileWriteUnknown) }
        if FileManager.default.fileExists(atPath: destination.path) { _ = try FileManager.default.replaceItemAt(destination, withItemAt: stage) }
        else { try FileManager.default.moveItem(at: stage, to: destination) }
      })
      let transfer = TransferWorkspace(groups: [.init(name: "Incoming", projects: [])], settings: .init(appearance: .dark, fontSize: 17, organizations: []))
      XCTAssertThrowsError(try store.mergeTransfer(transfer))
      XCTAssertEqual(store.groups.map(\.name), ["Saved"])
      XCTAssertEqual(store.preferences.appearance, .light)
      XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("workspace.json")), workspaceBefore)
      XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("preferences.json")), preferencesBefore)
    }
  }

  func testOrganizationAndMemberCRUDKeepsReusableMemberSession() async throws {
    let root = try folder()
    await MainActor.run {
      let store = WorkspaceStore(root: root)
      store.addGroup("G"); let group = store.groups[0].id; store.addProject("P", group: group)
      let project = store.groups[0].projects[0].id
      store.addOrganization("Org"); let org = store.organizations[0].id
      store.addMember("Before", role: .member, organization: org, project: project, profileID: nil)
      let member = store.organizations[0].members[0].id
      let session = store.memberSession(member)
      store.updateMember(member, name: "After", role: .pl, project: project, profileID: nil)
      store.updateOrganization(org, name: "Renamed")
      XCTAssertTrue(session === store.memberSession(member))
      XCTAssertEqual(store.member(member)?.name, "After")
      XCTAssertEqual(store.member(member)?.role, .pl)
      XCTAssertEqual(store.organizations[0].name, "Renamed")
      store.removeMember(member)
      XCTAssertNil(store.member(member))
    }
  }

  func testHandoffResumeRequiresConsentAndFreshMatchingDatabaseRow() async throws {
    let root = try folder(); let db = try sampleDatabase(in: root)
    try await MainActor.run {
      let store = WorkspaceStore(root: root.appendingPathComponent("workspace"), database: db)
      store.addGroup("G"); store.addProject("P", group: store.groups[0].id)
      let project = try XCTUnwrap(store.project)
      let handoff = ConversationHandoff(id: UUID().uuidString, title: "missing", folderHint: "P")
      XCTAssertNotNil(store.handoffResumeReason(handoff, for: project))
      store.historyConsent = true
      XCTAssertNotNil(store.handoffResumeReason(handoff, for: project))
    }
  }
}
