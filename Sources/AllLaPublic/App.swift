import AppKit
import SQLite3
import SwiftTerm
import SwiftUI

func label(_ ko: String, _ en: String) -> String {
  Locale.preferredLanguages.first?.hasPrefix("ko") == true ? ko : en
}

@main struct AllLaPublicApp: App {
  @StateObject private var store = WorkspaceStore()
  var body: some Scene {
    Window("All La Public", id: "workspace") {
      MainView().environmentObject(store).preferredColorScheme(store.colorScheme)
    }.defaultSize(width: 1120, height: 730)
  }
}

struct Project: Identifiable, Codable, Hashable {
  var id = UUID()
  var name: String
  var folder: String?
  var profileID: UUID?
}
struct Group: Identifiable, Codable, Hashable {
  var id = UUID()
  var name: String
  var projects: [Project] = []
  var unassigned: Bool? = nil
}
struct SavedWorkspace: Codable { var groups: [Group] = [] }

enum Appearance: String, Codable, CaseIterable, Identifiable {
  case system, light, dark
  var id: String { rawValue }
  var colorScheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}
enum Agent: String, Codable, CaseIterable, Identifiable { case codex, claude; var id: String { rawValue } }
enum PermissionMode: String, Codable, CaseIterable, Identifiable {
  case onRequest, fullAccess
  var id: String { rawValue }
}
struct TerminalProfile: Codable, Identifiable, Hashable { var id = UUID(); var name: String; var agent: Agent; var permission: PermissionMode = .onRequest }
enum TerminalLaunchPlan {
  static func failure(profile: TerminalProfile?, resume: String?, executableAvailable: Bool, profileDirectoryAvailable: Bool) -> String? {
    if resume != nil && profile != nil { return "dedicated-profile-resume" }
    if (resume != nil || profile != nil) && !executableAvailable { return "executable-unavailable" }
    if profile != nil && !profileDirectoryAvailable { return "profile-directory-unavailable" }
    return nil
  }
  static func arguments(for profile: TerminalProfile) -> [String] {
    guard profile.agent == .codex else { return [] }
    let authStore = ["-c", "cli_auth_credentials_store=\"file\""]
    return profile.permission == .fullAccess
      ? authStore + ["--ask-for-approval", "never", "--sandbox", "danger-full-access"]
      : authStore + ["--ask-for-approval", "on-request"]
  }
  static func sanitizedEnvironment(_ environment: [String: String]) -> [String: String] {
    environment.filter { key, _ in
      !key.hasPrefix("XPC_") && !key.hasPrefix("DYLD_")
        && !["CODEX_THREAD_ID", "CODEX_INTERNAL_ORIGINATOR_OVERRIDE", "TERM_SESSION_ID", "CODEX_SQLITE_HOME", "CODEX_HOME"].contains(key)
        && !["TOKEN", "KEY", "SECRET", "PASSWORD", "CREDENTIAL", "AUTH"].contains(where: { key.localizedCaseInsensitiveContains($0) })
    }
  }
}
struct PublicPreferences: Codable {
  var appearance: Appearance = .system
  var fontSize: Double = 13
  var profiles: [TerminalProfile] = [
    .init(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, name: "Codex 1", agent: .codex), .init(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, name: "Codex 2", agent: .codex),
    .init(id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!, name: "Claude 1", agent: .claude), .init(id: UUID(uuidString: "00000000-0000-4000-8000-000000000004")!, name: "Claude 2", agent: .claude)]
}

@MainActor final class WorkspaceStore: ObservableObject {
  @Published private(set) var groups: [Group] = []
  @Published private(set) var selectedProject: UUID?
  @Published private(set) var issue: String?
  @Published private(set) var history: [CodexConversation] = []
  @Published var historyConsent = false { didSet { loadHistory() } }
  @Published private(set) var preferences = PublicPreferences()
  private var sessions = [UUID: TerminalSession]()
  private let file: URL
  private let db: URL
  private let preferencesFile: URL
  private let profilesRoot: URL
  private var locked = false
  private var savedGroups: [Group] = []

  init(
    root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("org.allla.publicbeta"),
    database: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(
      ".codex/state_5.sqlite")
  ) {
    file = root.appendingPathComponent("workspace.json")
    db = database
    preferencesFile = root.appendingPathComponent("preferences.json")
    profilesRoot = root.appendingPathComponent("profiles", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: file.path) {
        let decoded = try JSONDecoder().decode(SavedWorkspace.self, from: Data(contentsOf: file)).groups
        let ids = decoded.map(\.id) + decoded.flatMap { $0.projects.map(\.id) }
        guard Set(ids).count == ids.count else { throw CocoaError(.fileReadCorruptFile) }
        groups = decoded
        savedGroups = decoded
      }
    } catch {
      locked = true
      issue = label(
        "저장된 작업 목록을 읽지 못했습니다. 원본을 보호하기 위해 저장을 중지했습니다.",
        "Can't read workspace.json. Saving is disabled to protect the original file.")
    }
    if FileManager.default.fileExists(atPath: preferencesFile.path) {
      do { preferences = try JSONDecoder().decode(PublicPreferences.self, from: Data(contentsOf: preferencesFile)) }
      catch { issue = label("설정 파일을 읽지 못해 기본 설정을 사용합니다.", "Could not read preferences; using defaults.") }
    }
  }

  var project: Project? { groups.flatMap(\.projects).first { $0.id == selectedProject } }
  var colorScheme: ColorScheme? { preferences.appearance.colorScheme }
  var profiles: [TerminalProfile] { preferences.profiles }
  func profile(_ id: UUID?) -> TerminalProfile? { preferences.profiles.first { $0.id == id } }
  func profileForLaunch(_ project: Project) -> TerminalProfile? {
    guard let profileID = project.profileID else { return nil }
    guard let profile = profile(profileID) else {
      historyConsent = false
      history = []
      issue = label(
        "저장된 전용 프로필을 찾을 수 없어 터미널을 열지 않았습니다.",
        "The saved dedicated profile is unavailable, so no terminal was opened.")
      return nil
    }
    return profile
  }
  func updatePreferences(appearance: Appearance? = nil, fontSize: Double? = nil, profiles: [TerminalProfile]? = nil) {
    let previous = preferences
    if let appearance { preferences.appearance = appearance }; if let fontSize { preferences.fontSize = min(max(fontSize, 10), 24) }; if let profiles { preferences.profiles = profiles }
    do { try JSONEncoder().encode(preferences).write(to: preferencesFile, options: .atomic) }
    catch { preferences = previous; issue = label("설정을 저장하지 못했습니다.", "Could not save preferences.") }
  }
  func profileDirectory(for profile: TerminalProfile) -> URL { profilesRoot.appendingPathComponent(profile.id.uuidString, isDirectory: true) }
  func session(_ id: UUID) -> TerminalSession {
    if let existing = sessions[id] { return existing }
    let session = TerminalSession()
    sessions[id] = session
    return session
  }
  func select(_ id: UUID?) {
    guard selectedProject != id else { return }
    selectedProject = id
    historyConsent = false
  }
  func addGroup(_ name: String) {
    guard !name.isEmpty else { return }
    groups.append(Group(name: name))
    save()
  }
  func addProject(_ name: String, group: UUID) {
    guard !name.isEmpty, let i = groups.firstIndex(where: { $0.id == group }) else { return }
    let project = Project(name: name)
    groups[i].projects.append(project)
    select(project.id)
    save()
  }
  func rename(_ id: UUID, to name: String) {
    guard !name.isEmpty else { return }
    for i in groups.indices {
      if groups[i].id == id && groups[i].unassigned != true { groups[i].name = name }
      if let j = groups[i].projects.firstIndex(where: { $0.id == id }) {
        groups[i].projects[j].name = name
      }
    }
    save()
  }
  func remove(_ id: UUID) {
    if let i = groups.firstIndex(where: { $0.id == id && $0.unassigned != true }) {
      let children = groups.remove(at: i).projects
      if !children.isEmpty {
        if let j = groups.firstIndex(where: { $0.unassigned == true }) {
          groups[j].projects += children
        } else {
          groups.append(
            Group(name: label("미분류 프로젝트", "Unassigned"), projects: children, unassigned: true))
        }
      }
    } else {
      guard sessions[id]?.terminal == nil else { return }
      for i in groups.indices { groups[i].projects.removeAll { $0.id == id } }
      sessions[id] = nil
      if selectedProject == id { select(nil) }
    }
    save()
  }
  func setFolder(_ folder: URL) {
    guard let id = selectedProject, sessions[id]?.terminal == nil else { return }
    for i in groups.indices {
      if let j = groups[i].projects.firstIndex(where: { $0.id == id }) {
        groups[i].projects[j].folder = folder.standardizedFileURL.path
      }
    }
    historyConsent = false
    save()
  }
  func setProfile(_ profileID: UUID?) {
    guard let id = selectedProject, sessions[id]?.terminal == nil, profileID == nil || profile(profileID) != nil else { issue = label("알 수 없는 프로필은 열 수 없습니다.", "Unknown profiles cannot be opened."); return }
    for i in groups.indices { if let j = groups[i].projects.firstIndex(where: { $0.id == id }) { groups[i].projects[j].profileID = profileID } }
    historyConsent = false
    history = []
    save()
  }
  func loadHistory() {
    history = []
    guard historyConsent, project?.profileID == nil, let path = project?.folder else { return }
    history = CodexHistory.read(projectPath: path, dbURL: db)
  }
  private func restoreSavedWorkspace() {
    groups = savedGroups
    if project == nil { selectedProject = nil }
    historyConsent = false
  }
  private func save() {
    guard !locked else {
      restoreSavedWorkspace()
      return
    }
    do {
      let data = try JSONEncoder().encode(SavedWorkspace(groups: groups))
      try data.write(to: file, options: .atomic)
      savedGroups = groups
      issue = nil
    } catch {
      restoreSavedWorkspace()
      issue = label(
        "저장에 실패해 마지막으로 저장한 목록으로 되돌렸습니다.",
        "Could not save changes. Restored the last saved workspace.")
    }
  }
}

struct CodexConversation: Identifiable, Hashable {
  let id: String
  let title: String
  let folder: String
  let updated: Date
}

enum CodexHistory {
  static func isWithinProject(_ candidate: String, project: String) -> Bool {
    guard candidate.hasPrefix("/"), project.hasPrefix("/") else { return false }
    let root = URL(fileURLWithPath: project).standardizedFileURL.resolvingSymlinksInPath().path
    let cwd = URL(fileURLWithPath: candidate).standardizedFileURL.resolvingSymlinksInPath().path
    return cwd == root || cwd.hasPrefix(root + "/")
  }
  static func read(projectPath: String, dbURL: URL) -> [CodexConversation] {
    var handle: OpaquePointer?
    defer { if let handle { sqlite3_close(handle) } }
    guard
      sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        == SQLITE_OK, let db = handle
    else { return [] }
    let sql = """
      SELECT id,cwd,COALESCE(NULLIF(name,''),title,''),COALESCE(updated_at_ms,updated_at*1000)
      FROM threads WHERE archived=0 AND (cwd=?1 OR substr(cwd,1,length(?1)+1)=?1||'/')
      ORDER BY COALESCE(updated_at_ms,updated_at*1000) DESC LIMIT 400
      """
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
    defer { sqlite3_finalize(stmt) }
    sqlite3_bind_text(stmt, 1, projectPath, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    var rows = [CodexConversation]()
    while sqlite3_step(stmt) == SQLITE_ROW {
      func text(_ i: Int32) -> String {
        sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? ""
      }
      let id = text(0)
      let cwd = text(1)
      let title = text(2)
      guard UUID(uuidString: id) != nil, isWithinProject(cwd, project: projectPath) else {
        continue
      }
      rows.append(
        .init(
          id: id,
          title: title.isEmpty
            ? label("제목 없는 대화", "Untitled conversation") : String(title.prefix(160)), folder: cwd,
          updated: Date(timeIntervalSince1970: Double(sqlite3_column_int64(stmt, 3)) / 1000)))
    }
    return rows
  }
}

final class TerminalSession: NSObject, ObservableObject, LocalProcessTerminalViewDelegate {
  @Published var terminal: LocalProcessTerminalView?
  @Published var message = label(
    "폴더를 고르고 터미널을 열어 보세요.", "Choose a project folder to open a local shell.")
  func open(folder: String, profile: TerminalProfile? = nil, profileDirectory: URL? = nil, fontSize: Double = 13, resume: String? = nil) {
    var directory: ObjCBool = false
    guard terminal == nil, FileManager.default.fileExists(atPath: folder, isDirectory: &directory),
      directory.boolValue
    else {
      message = label("작업 폴더를 확인하세요.", "Check your working directory.")
      return
    }
    let executable = locate(resume != nil ? "codex" : (profile?.agent.rawValue ?? "zsh"))
    let canCreateProfileDirectory: Bool
    if let profileDirectory {
      do { try FileManager.default.createDirectory(at: profileDirectory, withIntermediateDirectories: true); canCreateProfileDirectory = true }
      catch { canCreateProfileDirectory = false }
    } else { canCreateProfileDirectory = true }
    if let failure = TerminalLaunchPlan.failure(profile: profile, resume: resume, executableAvailable: executable != nil, profileDirectoryAvailable: canCreateProfileDirectory) {
      message = label("터미널을 열 수 없습니다: \(failure)", "Could not open terminal: \(failure)")
      return
    }
    var env = TerminalLaunchPlan.sanitizedEnvironment(ProcessInfo.processInfo.environment)
    env["PWD"] = folder
    env["TERM"] = "xterm-256color"
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
    let view = LocalProcessTerminalView(frame: .init(x: 0, y: 0, width: 800, height: 500))
    view.processDelegate = self
    view.font = NSFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
    view.nativeBackgroundColor = .init(srgbRed: 0.055, green: 0.07, blue: 0.10, alpha: 1)
    view.nativeForegroundColor = .init(white: 0.9, alpha: 1)
    terminal = view
    message = ""
    if let resume, let codex = executable, UUID(uuidString: resume) != nil {
      if let profileDirectory { env["CODEX_HOME"] = profileDirectory.path }
      view.startProcess(
        executable: codex, args: ["resume", "-C", folder, resume],
        environment: env.map { "\($0.key)=\($0.value)" }, currentDirectory: folder)
    } else if resume != nil {
      terminal = nil
      message = "Codex is not available, or this conversation ID is invalid."
    } else if let profile, let executable {
      if let profileDirectory {
        env[profile.agent == .codex ? "CODEX_HOME" : "CLAUDE_CONFIG_DIR"] = profileDirectory.path
      }
      let args = TerminalLaunchPlan.arguments(for: profile)
      view.startProcess(executable: executable, args: args,
        environment: env.map { "\($0.key)=\($0.value)" }, currentDirectory: folder)
    } else if profile != nil {
      terminal = nil
      message = label("선택한 도구를 찾지 못했습니다. 프로젝트와 선택은 유지됩니다.", "The selected tool was not found. Your project and selection were kept.")
    } else {
      view.startProcess(
        executable: "/bin/zsh", args: ["-il"], environment: env.map { "\($0.key)=\($0.value)" },
        currentDirectory: folder)
    }
  }
  private func locate(_ command: String) -> String? {
    ["/opt/homebrew/bin/", "/usr/local/bin/", NSHomeDirectory() + "/.local/bin/"].map {
      $0 + command
    }.first { FileManager.default.isExecutableFile(atPath: $0) }
  }
  func processFailedToStart(source: TerminalView, error: LocalProcessError) {
    guard source === terminal else { return }
    terminal = nil
    message = label("터미널을 열지 못했습니다.", "The local terminal could not start.")
  }
  func processTerminated(source: TerminalView, exitCode: Int32?) {
    guard source === terminal else { return }
    terminal = nil
    message = label("터미널이 종료됐습니다.", "Terminal closed.")
  }
  func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
  func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
  func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
  func notificationPosted(source: TerminalView, title: String, body: String) {}
  func bellRang(source: TerminalView, style: BellStyle) {}
}

struct TerminalHost: NSViewRepresentable {
  let terminal: LocalProcessTerminalView
  func makeNSView(context: Context) -> LocalProcessTerminalView { terminal }
  func updateNSView(_ nsView: LocalProcessTerminalView, context: Context) {}
}
