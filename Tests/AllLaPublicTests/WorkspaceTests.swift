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
}
