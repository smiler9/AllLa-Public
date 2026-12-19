import AppKit
import CommonCrypto
import CryptoKit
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
  var favorite = false
  /// Metadata only. Conversation text never becomes part of the workspace or a transfer file.
  var handoffs: [ConversationHandoff] = []
  enum CodingKeys: String, CodingKey { case id, name, folder, profileID, handoffs, favorite }
  init(id: UUID = UUID(), name: String, folder: String? = nil, profileID: UUID? = nil, handoffs: [ConversationHandoff] = [], favorite: Bool = false) { self.id = id; self.name = name; self.folder = folder; self.profileID = profileID; self.handoffs = handoffs; self.favorite = favorite }
  init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(); name = try c.decode(String.self, forKey: .name); folder = try c.decodeIfPresent(String.self, forKey: .folder); profileID = try c.decodeIfPresent(UUID.self, forKey: .profileID); handoffs = try c.decodeIfPresent([ConversationHandoff].self, forKey: .handoffs) ?? []; favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false }
}
struct ConversationHandoff: Identifiable, Codable, Hashable {
  var id: String
  var title: String
  var folderHint: String
  var summary: String = ""
}
struct Group: Identifiable, Codable, Hashable {
  var id = UUID()
  var name: String
  var projects: [Project] = []
  var unassigned: Bool? = nil
}
struct SavedWorkspace: Codable { var groups: [Group] = [] }

/// Portable data deliberately omits absolute paths, profiles, credentials, consent, and conversation bodies.
struct TransferWorkspace: Codable, Equatable {
  /// This is the source project's stable identifier, never a local path or profile identifier.
  struct Project: Codable, Equatable {
    var id: UUID
    var name: String; var folderHint: String?; var handoffs: [ConversationHandoff]; var favorite: Bool = false
    init(id: UUID = UUID(), name: String, folderHint: String?, handoffs: [ConversationHandoff], favorite: Bool = false) { self.id = id; self.name = name; self.folderHint = folderHint; self.handoffs = handoffs; self.favorite = favorite }
    enum CodingKeys: String, CodingKey { case id, name, folderHint, handoffs, favorite }
    init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(); name = try c.decode(String.self, forKey: .name); folderHint = try c.decodeIfPresent(String.self, forKey: .folderHint); handoffs = try c.decodeIfPresent([ConversationHandoff].self, forKey: .handoffs) ?? []; favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false }
  }
  struct Group: Codable, Equatable { var name: String; var projects: [Project]; var unassigned: Bool = false }
  struct Member: Codable, Equatable { var name: String; var role: TeamRole; var projectIDs: [UUID] }
  struct Organization: Codable, Equatable { var name: String; var members: [Member] }
  struct Settings: Codable, Equatable { var appearance: Appearance; var fontSize: Double; var organizations: [Organization] }
  var format = 1
  var groups: [Group]
  var settings: Settings? = nil
}

enum TransferError: LocalizedError, Equatable {
  case malformed, wrongPassword, unsupported, noChanges, saveFailed
  var errorDescription: String? {
    switch self { case .malformed: return label("백업 파일이 손상되었거나 허용 범위를 벗어났습니다.", "The backup is damaged or exceeds safe limits."); case .wrongPassword: return label("암호가 맞지 않거나 백업이 변경되었습니다.", "The password is incorrect or the backup was changed."); case .unsupported: return label("지원하지 않는 백업 형식입니다.", "This backup format is not supported."); case .noChanges: return label("가져올 새 프로젝트가 없습니다.", "There are no new projects to import."); case .saveFailed: return label("가져온 작업 목록을 저장하지 못했습니다.", "The imported workspace could not be saved.") }
  }
}

enum EncryptedTransfer {
  private struct Envelope: Codable { var format: Int; var salt: Data; var iterations: Int; var nonce: Data; var ciphertext: Data }
  // CommonCrypto PBKDF2-HMAC-SHA256 plus AES-GCM provides authenticated encrypted transfer data.
  static func seal(_ workspace: TransferWorkspace, password: String, salt: Data = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })) throws -> Data {
    try validate(workspace)
    let key = SymmetricKey(data: try pbkdf2(password: Data(password.utf8), salt: salt, iterations: 120_000, length: 32))
    let sealed = try AES.GCM.seal(JSONEncoder().encode(workspace), using: key)
    let data = try JSONEncoder().encode(Envelope(format: 1, salt: salt, iterations: 120_000, nonce: sealed.nonce.withUnsafeBytes(Data.init), ciphertext: sealed.ciphertext + sealed.tag))
    guard data.count <= 10 * 1024 * 1024 else { throw TransferError.malformed }
    return data
  }
  static func open(_ data: Data, password: String) throws -> TransferWorkspace {
    guard data.count > 0, data.count <= 10 * 1024 * 1024,
      let envelope = try? JSONDecoder().decode(Envelope.self, from: data), envelope.format == 1,
      envelope.salt.count == 16, envelope.nonce.count == 12, envelope.iterations == 120_000,
      envelope.ciphertext.count >= 16, envelope.ciphertext.count <= 10 * 1024 * 1024 else { throw TransferError.malformed }
    let key = SymmetricKey(data: try pbkdf2(password: Data(password.utf8), salt: envelope.salt, iterations: envelope.iterations, length: 32))
    do {
      let box = try AES.GCM.SealedBox(combined: envelope.nonce + envelope.ciphertext)
      let workspace = try JSONDecoder().decode(TransferWorkspace.self, from: AES.GCM.open(box, using: key))
      try validate(workspace)
      return workspace
    } catch let error as TransferError { throw error }
    catch { throw TransferError.wrongPassword }
  }
  static func validate(_ workspace: TransferWorkspace) throws {
    guard workspace.format == 1, workspace.groups.count <= 200 else { throw TransferError.malformed }
    var projectIDs = Set<UUID>()
    func valid(_ text: String, _ limit: Int = 2_000) -> Bool { !text.isEmpty && text.count <= limit }
    for group in workspace.groups {
      guard valid(group.name), group.projects.count <= 2_000 else { throw TransferError.malformed }
      for project in group.projects {
        guard projectIDs.insert(project.id).inserted, valid(project.name), project.handoffs.count <= 5_000,
          project.folderHint.map({ $0.count <= 255 && !$0.contains("\0") }) ?? true else { throw TransferError.malformed }
        guard project.handoffs.allSatisfy({ UUID(uuidString: $0.id) != nil && valid($0.title) && $0.folderHint.count <= 255 && $0.summary.count <= 2_000 }) else { throw TransferError.malformed }
      }
    }
    if let settings = workspace.settings { guard settings.fontSize >= 10, settings.fontSize <= 24, settings.organizations.count <= 200, settings.organizations.allSatisfy({ valid($0.name) && $0.members.count <= 2_000 && $0.members.allSatisfy { valid($0.name) && $0.projectIDs.allSatisfy(projectIDs.contains) } }) else { throw TransferError.malformed } }
  }
  private static func pbkdf2(password: Data, salt: Data, iterations: Int, length: Int) throws -> Data {
    guard password.count <= 4_096, salt.count == 16, iterations == 120_000, length == 32 else { throw TransferError.malformed }
    var output = Data(repeating: 0, count: length)
    let status = output.withUnsafeMutableBytes { out in password.withUnsafeBytes { pass in salt.withUnsafeBytes { salt in
      CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass.bindMemory(to: Int8.self).baseAddress, password.count, salt.bindMemory(to: UInt8.self).baseAddress, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), out.bindMemory(to: UInt8.self).baseAddress, length)
    } } }
    guard status == kCCSuccess else { throw TransferError.malformed }
    return output
  }
}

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
enum TeamRole: String, Codable, CaseIterable, Identifiable { case lead, pl, member; var id: String { rawValue } }
struct TeamMember: Codable, Identifiable, Hashable { var id = UUID(); var name: String; var role: TeamRole = .member; var projectIDs: [UUID] = []; var profileID: UUID? }
struct Organization: Codable, Identifiable, Hashable { var id = UUID(); var name: String; var members: [TeamMember] = [] }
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
  var onboardingComplete = false
  var organizations: [Organization] = []
  enum CodingKeys: String, CodingKey { case appearance, fontSize, profiles, onboardingComplete, organizations }
  init() {}
  init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); appearance = try c.decodeIfPresent(Appearance.self, forKey: .appearance) ?? .system; fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 13; profiles = try c.decodeIfPresent([TerminalProfile].self, forKey: .profiles) ?? PublicPreferences().profiles; onboardingComplete = try c.decodeIfPresent(Bool.self, forKey: .onboardingComplete) ?? false; organizations = try c.decodeIfPresent([Organization].self, forKey: .organizations) ?? [] }
}

@MainActor final class WorkspaceStore: ObservableObject {
  @Published private(set) var groups: [Group] = []
  @Published private(set) var selectedProject: UUID?
  @Published private(set) var issue: String?
  @Published private(set) var history: [CodexConversation] = []
  @Published var historyConsent = false { didSet { loadHistory() } }
  @Published private(set) var preferences = PublicPreferences()
  private var sessions = [UUID: TerminalSession]()
  private var memberSessions = [UUID: TerminalSession]()
  private let file: URL
  private let db: URL
  private let preferencesFile: URL
  private let profilesRoot: URL
  private let replaceFile: (URL, URL) throws -> Void
  private var locked = false
  private var savedGroups: [Group] = []

  init(
    root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("org.allla.publicbeta"),
    database: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(
      ".codex/state_5.sqlite"),
    replacer: @escaping (URL, URL) throws -> Void = { stage, destination in
      if FileManager.default.fileExists(atPath: destination.path) { _ = try FileManager.default.replaceItemAt(destination, withItemAt: stage) }
      else { try FileManager.default.moveItem(at: stage, to: destination) }
    }
  ) {
    file = root.appendingPathComponent("workspace.json")
    db = database
    preferencesFile = root.appendingPathComponent("preferences.json")
    profilesRoot = root.appendingPathComponent("profiles", isDirectory: true)
    replaceFile = replacer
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
  func project(_ id: UUID) -> Project? { groups.flatMap(\.projects).first { $0.id == id } }
  var colorScheme: ColorScheme? { preferences.appearance.colorScheme }
  var profiles: [TerminalProfile] { preferences.profiles }
  var organizations: [Organization] { preferences.organizations }
  func member(_ id: UUID) -> TeamMember? { preferences.organizations.flatMap(\.members).first { $0.id == id } }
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
  func profileForMemberLaunch(_ member: TeamMember) -> TerminalProfile? {
    guard let profileID = member.profileID else { return nil }
    guard let profile = profile(profileID) else { issue = label("저장된 전용 프로필을 찾을 수 없어 터미널을 열지 않았습니다.", "The saved dedicated profile is unavailable, so no terminal was opened."); return nil }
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
  func memberSession(_ id: UUID) -> TerminalSession { if let session = memberSessions[id] { return session }; let session = TerminalSession(); memberSessions[id] = session; return session }
  func addOrganization(_ name: String) { guard !name.isEmpty else { return }; preferences.organizations.append(Organization(name: name)); savePreferences() }
  func addMember(_ name: String, role: TeamRole, organization: UUID, project: UUID?, profileID: UUID?) {
    guard let index = preferences.organizations.firstIndex(where: { $0.id == organization }), !name.isEmpty, profileID == nil || profile(profileID) != nil else { return }
    preferences.organizations[index].members.append(TeamMember(name: name, role: role, projectIDs: project.map { [$0] } ?? [], profileID: profileID)); savePreferences()
  }
  func updateOrganization(_ id: UUID, name: String) { guard !name.isEmpty, let i = preferences.organizations.firstIndex(where: { $0.id == id }) else { return }; preferences.organizations[i].name = name; savePreferences() }
  func removeOrganization(_ id: UUID) { guard let org = preferences.organizations.first(where: { $0.id == id }), !org.members.contains(where: { memberSessions[$0.id]?.terminal != nil }) else { issue = label("열린 팀원 터미널이 있는 조직은 삭제할 수 없습니다.", "An organization with an open member terminal cannot be removed."); return }; preferences.organizations.removeAll { $0.id == id }; savePreferences() }
  func updateMember(_ id: UUID, name: String, role: TeamRole, project: UUID?, profileID: UUID?) {
    guard !name.isEmpty, (profileID == nil || profile(profileID) != nil) else { return }
    for i in preferences.organizations.indices { if let j = preferences.organizations[i].members.firstIndex(where: { $0.id == id }) { guard memberSessions[id]?.terminal == nil else { issue = label("열린 팀원은 편집할 수 없습니다.", "An open member cannot be edited."); return }; preferences.organizations[i].members[j].name = name; preferences.organizations[i].members[j].role = role; preferences.organizations[i].members[j].projectIDs = project.map { [$0] } ?? []; preferences.organizations[i].members[j].profileID = profileID; savePreferences(); return } }
  }
  func removeMember(_ id: UUID) { guard memberSessions[id]?.terminal == nil else { issue = label("열린 팀원 터미널은 삭제할 수 없습니다.", "An open member terminal cannot be removed."); return }; for i in preferences.organizations.indices { preferences.organizations[i].members.removeAll { $0.id == id } }; savePreferences() }
  func toggleFavorite(_ id: UUID) { for i in groups.indices { if let j = groups[i].projects.firstIndex(where: { $0.id == id }) { groups[i].projects[j].favorite.toggle() } }; save() }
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
      guard sessions[id]?.terminal == nil, !hasOpenMemberTerminal(for: id) else { issue = label("열린 팀원 터미널에 연결된 프로젝트는 삭제할 수 없습니다.", "A project linked to an open member terminal cannot be removed."); return }
      for i in groups.indices { groups[i].projects.removeAll { $0.id == id } }
      sessions[id] = nil
      if selectedProject == id { select(nil) }
    }
    save()
  }
  func setFolder(_ folder: URL) {
    guard let id = selectedProject, sessions[id]?.terminal == nil, !hasOpenMemberTerminal(for: id) else { issue = label("열린 팀원 터미널에 연결된 프로젝트의 폴더는 바꿀 수 없습니다.", "The folder for a project linked to an open member terminal cannot be changed."); return }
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
  func resumableConversation(_ handoff: ConversationHandoff, for project: Project) -> CodexConversation? {
    guard historyConsent, project.profileID == nil, let folder = project.folder else { return nil }
    return CodexHistory.read(projectPath: folder, dbURL: db).first { $0.id == handoff.id && CodexHistory.isWithinProject($0.folder, project: folder) }
  }
  func handoffResumeReason(_ handoff: ConversationHandoff, for project: Project) -> String? {
    guard historyConsent else { return label("로컬 대화 조회 동의가 필요합니다.", "Allow local history to resume.") }
    guard project.profileID == nil else { return label("전용 프로필 대화는 기본 이력에서 재개할 수 없습니다.", "Dedicated-profile conversations cannot resume from default history.") }
    return resumableConversation(handoff, for: project) == nil ? label("같은 UUID와 프로젝트 폴더의 로컬 대화를 찾지 못했습니다.", "No local conversation with this UUID in the project folder was found.") : nil
  }
  private func hasOpenMemberTerminal(for projectID: UUID) -> Bool { preferences.organizations.flatMap(\.members).contains { $0.projectIDs.contains(projectID) && memberSessions[$0.id]?.terminal != nil } }
  func setHandoff(_ row: CodexConversation, included: Bool) {
    guard let id = selectedProject else { return }
    for groupIndex in groups.indices {
      guard let projectIndex = groups[groupIndex].projects.firstIndex(where: { $0.id == id }) else { continue }
      if included {
        let handoff = ConversationHandoff(id: row.id, title: row.title, folderHint: URL(fileURLWithPath: row.folder).lastPathComponent)
        if !groups[groupIndex].projects[projectIndex].handoffs.contains(where: { $0.id == row.id }) { groups[groupIndex].projects[projectIndex].handoffs.append(handoff) }
      } else { groups[groupIndex].projects[projectIndex].handoffs.removeAll { $0.id == row.id } }
    }
    save()
  }
  func updateHandoffSummary(_ handoff: ConversationHandoff, summary: String) {
    guard let id = selectedProject else { return }
    for groupIndex in groups.indices { if let projectIndex = groups[groupIndex].projects.firstIndex(where: { $0.id == id }), let handoffIndex = groups[groupIndex].projects[projectIndex].handoffs.firstIndex(where: { $0.id == handoff.id }) { groups[groupIndex].projects[projectIndex].handoffs[handoffIndex].summary = String(summary.prefix(2_000)); save(); return } }
  }
  func completeOnboarding() { updatePreferences(); preferences.onboardingComplete = true; savePreferences() }
  var codexIsInstalled: Bool {
    ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", NSHomeDirectory() + "/.local/bin/codex"]
      .contains { FileManager.default.isExecutableFile(atPath: $0) }
  }
  /// This deliberately returns metadata only. It is used before any workspace project exists.
  func availableCodexConversations() -> [CodexConversation] {
    CodexHistory.readAll(dbURL: db)
  }
  /// Adds only the explicitly checked conversations. The inferred group/project names are previews
  /// derived from their working directories; dedicated profiles and credentials are never copied.
  @discardableResult func importConversations(_ conversations: [CodexConversation]) -> Bool {
    guard !conversations.isEmpty else { return false }
    let before = groups
    let selectedBefore = selectedProject
    var added: UUID?
    let known = Set(groups.flatMap { $0.projects.flatMap { $0.handoffs.map(\.id) } })
    for row in conversations where !known.contains(row.id) {
      let folder = URL(fileURLWithPath: row.folder).standardizedFileURL
      let projectName = folder.lastPathComponent.isEmpty ? label("가져온 작업", "Imported work") : folder.lastPathComponent
      let groupName = folder.deletingLastPathComponent().lastPathComponent.isEmpty
        ? label("가져온 작업", "Imported work") : folder.deletingLastPathComponent().lastPathComponent
      let groupIndex: Int
      if let index = groups.firstIndex(where: { $0.name == groupName && $0.unassigned != true }) { groupIndex = index }
      else { groups.append(Group(name: groupName)); groupIndex = groups.count - 1 }
      let projectIndex: Int
      if let index = groups[groupIndex].projects.firstIndex(where: { $0.folder == folder.path && $0.profileID == nil }) { projectIndex = index }
      else {
        groups[groupIndex].projects.append(Project(name: projectName, folder: folder.path))
        projectIndex = groups[groupIndex].projects.count - 1
      }
      let handoff = ConversationHandoff(id: row.id, title: row.title, folderHint: projectName)
      if !groups[groupIndex].projects[projectIndex].handoffs.contains(where: { $0.id == row.id }) {
        groups[groupIndex].projects[projectIndex].handoffs.append(handoff)
        added = groups[groupIndex].projects[projectIndex].id
      }
    }
    if let added {
      select(added)
      guard save() else {
        groups = before; selectedProject = selectedBefore
        issue = label("대화를 저장하지 못해 가져오기를 완료하지 않았습니다.", "Could not save conversations, so import was not completed.")
        return false
      }
      return true
    }
    issue = label("선택한 대화는 이미 가져왔습니다.", "The selected conversations were already imported.")
    return false
  }
  func transferData() -> TransferWorkspace {
    let settings = TransferWorkspace.Settings(appearance: preferences.appearance, fontSize: preferences.fontSize, organizations: preferences.organizations.map { organization in
      .init(name: organization.name, members: organization.members.map { member in .init(name: member.name, role: member.role, projectIDs: member.projectIDs.filter { project($0) != nil }) })
    })
    return .init(groups: groups.map { group in
      .init(name: group.name, projects: group.projects.map { project in
        .init(id: project.id, name: project.name, folderHint: project.folder.map { URL(fileURLWithPath: $0).lastPathComponent }, handoffs: project.handoffs, favorite: project.favorite)
      }, unassigned: group.unassigned == true)
    }, settings: settings)
  }
  func mergeTransfer(_ transfer: TransferWorkspace, reconnectingUnder root: URL? = nil) throws {
    guard transfer.format == 1 else { throw TransferError.unsupported }
    try EncryptedTransfer.validate(transfer)
    let before = groups
    let preferencesBefore = preferences
    let selectedBefore = selectedProject
    var importedProjectIDs = [UUID: UUID]()
    for importedGroup in transfer.groups {
      let groupIndex: Int
      if let existing = groups.firstIndex(where: { $0.name == importedGroup.name && ($0.unassigned == true) == importedGroup.unassigned }) { groupIndex = existing }
      else if importedGroup.unassigned, let existing = groups.firstIndex(where: { $0.unassigned == true }) { groupIndex = existing }
      else { groups.append(Group(name: importedGroup.name, unassigned: importedGroup.unassigned)); groupIndex = groups.count - 1 }
      for imported in importedGroup.projects {
        if let location = groups.indices.lazy.compactMap({ groupIndex in self.groups[groupIndex].projects.firstIndex(where: { $0.id == imported.id }).map { (groupIndex, $0) } }).first {
          importedProjectIDs[imported.id] = imported.id
          groups[location.0].projects[location.1].favorite = groups[location.0].projects[location.1].favorite || imported.favorite
          if groups[location.0].projects[location.1].profileID == nil {
            for handoff in imported.handoffs {
              if let existing = groups[location.0].projects[location.1].handoffs.firstIndex(where: { $0.id == handoff.id }) {
                if groups[location.0].projects[location.1].handoffs[existing].summary.isEmpty { groups[location.0].projects[location.1].handoffs[existing].summary = handoff.summary }
              } else { groups[location.0].projects[location.1].handoffs.append(handoff) }
            }
          }
          continue
        }
        // Old name-only backups have a fresh ID and must never attach to a same-named local project.
        // A duplicate source ID is already rejected by validate().
        let folder = imported.folderHint.flatMap { safeReconnect($0, under: root) }
        let local = Project(id: imported.id, name: imported.name, folder: folder, handoffs: imported.handoffs, favorite: imported.favorite)
        groups[groupIndex].projects.append(local)
        importedProjectIDs[imported.id] = local.id
      }
    }
    if let settings = transfer.settings {
      preferences.appearance = settings.appearance; preferences.fontSize = settings.fontSize
      for imported in settings.organizations {
        let index: Int
        if let existing = preferences.organizations.firstIndex(where: { $0.name == imported.name }) { index = existing }
        else { preferences.organizations.append(Organization(name: imported.name)); index = preferences.organizations.count - 1 }
        for member in imported.members where !preferences.organizations[index].members.contains(where: { $0.name == member.name && $0.role == member.role }) {
          let ids = member.projectIDs.compactMap { importedProjectIDs[$0] }
          preferences.organizations[index].members.append(TeamMember(name: member.name, role: member.role, projectIDs: ids, profileID: nil))
        }
      }
    }
    let stableEncoder = JSONEncoder(); stableEncoder.outputFormatting = [.sortedKeys]
    let preferencesChanged = (try? stableEncoder.encode(preferences)) != (try? stableEncoder.encode(preferencesBefore))
    guard groups != before || preferencesChanged else { throw TransferError.noChanges }
    do { try saveTransferTransaction(groups: groups, preferences: preferences) }
    catch { groups = before; preferences = preferencesBefore; selectedProject = selectedBefore; historyConsent = false; issue = label("백업을 저장하지 못해 현재 목록으로 되돌렸습니다.", "Could not save the backup import. The current workspace was restored."); throw TransferError.saveFailed }
    savedGroups = groups
    issue = nil
  }
  private func safeReconnect(_ hint: String, under root: URL?) -> String? {
    guard let root, !hint.isEmpty, hint == URL(fileURLWithPath: hint).lastPathComponent, !hint.contains("/") else { return nil }
    let base = root.standardizedFileURL.resolvingSymlinksInPath()
    let candidate = base.appendingPathComponent(hint).standardizedFileURL.resolvingSymlinksInPath()
    var isDirectory: ObjCBool = false
    guard candidate.path.hasPrefix(base.path + "/"), FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
    return candidate.path
  }
  /// The two independently persisted files are staged and decoded before either is replaced.
  /// On a replacement failure, byte-for-byte snapshots are put back (or removed when absent).
  private func saveTransferTransaction(groups: [Group], preferences: PublicPreferences) throws {
    guard !locked else { throw TransferError.saveFailed }
    let workspaceData = try JSONEncoder().encode(SavedWorkspace(groups: groups))
    let preferencesData = try JSONEncoder().encode(preferences)
    _ = try JSONDecoder().decode(SavedWorkspace.self, from: workspaceData)
    _ = try JSONDecoder().decode(PublicPreferences.self, from: preferencesData)
    let oldWorkspace = try snapshot(at: file)
    let oldPreferences = try snapshot(at: preferencesFile)
    if let oldWorkspace { _ = try JSONDecoder().decode(SavedWorkspace.self, from: oldWorkspace) }
    if let oldPreferences { _ = try JSONDecoder().decode(PublicPreferences.self, from: oldPreferences) }
    let workspaceStage = file.deletingLastPathComponent().appendingPathComponent(".workspace-\(UUID().uuidString).stage")
    let preferencesStage = preferencesFile.deletingLastPathComponent().appendingPathComponent(".preferences-\(UUID().uuidString).stage")
    defer { try? FileManager.default.removeItem(at: workspaceStage); try? FileManager.default.removeItem(at: preferencesStage) }
    do {
      try workspaceData.write(to: workspaceStage, options: .atomic)
      try preferencesData.write(to: preferencesStage, options: .atomic)
      try replaceFile(workspaceStage, file)
      try replaceFile(preferencesStage, preferencesFile)
    } catch {
      restore(oldWorkspace, at: file)
      restore(oldPreferences, at: preferencesFile)
      throw error
    }
  }
  private func snapshot(at url: URL) throws -> Data? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard values.isRegularFile == true, values.isSymbolicLink != true else { throw TransferError.saveFailed }
    return try Data(contentsOf: url)
  }
  private func restore(_ data: Data?, at destination: URL) {
    if let data { try? data.write(to: destination, options: .atomic) }
    else if let values = try? destination.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]), values.isRegularFile == true, values.isSymbolicLink != true { try? FileManager.default.removeItem(at: destination) }
  }
  private func savePreferences() {
    do { try JSONEncoder().encode(preferences).write(to: preferencesFile, options: .atomic) }
    catch { issue = label("설정을 저장하지 못했습니다.", "Could not save preferences.") }
  }
  private func restoreSavedWorkspace() {
    groups = savedGroups
    if project == nil { selectedProject = nil }
    historyConsent = false
  }
  @discardableResult private func save() -> Bool {
    guard !locked else {
      restoreSavedWorkspace()
      return false
    }
    do {
      let data = try JSONEncoder().encode(SavedWorkspace(groups: groups))
      try data.write(to: file, options: .atomic)
      savedGroups = groups
      issue = nil
      return true
    } catch {
      restoreSavedWorkspace()
      issue = label(
        "저장에 실패해 마지막으로 저장한 목록으로 되돌렸습니다.",
        "Could not save changes. Restored the last saved workspace.")
      return false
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
    read(dbURL: dbURL, projectPath: projectPath)
  }
  static func readAll(dbURL: URL) -> [CodexConversation] { read(dbURL: dbURL, projectPath: nil) }
  private static func read(dbURL: URL, projectPath: String?) -> [CodexConversation] {
    var handle: OpaquePointer?
    defer { if let handle { sqlite3_close(handle) } }
    guard
      sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        == SQLITE_OK, let db = handle
    else { return [] }
    let sql = projectPath == nil ? """
      SELECT id,cwd,COALESCE(NULLIF(name,''),title,''),COALESCE(updated_at_ms,updated_at*1000)
      FROM threads WHERE archived=0 ORDER BY COALESCE(updated_at_ms,updated_at*1000) DESC LIMIT 400
      """ : """
      SELECT id,cwd,COALESCE(NULLIF(name,''),title,''),COALESCE(updated_at_ms,updated_at*1000)
      FROM threads WHERE archived=0 AND (cwd=?1 OR substr(cwd,1,length(?1)+1)=?1||'/')
      ORDER BY COALESCE(updated_at_ms,updated_at*1000) DESC LIMIT 400
      """
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
    defer { sqlite3_finalize(stmt) }
    if let projectPath { sqlite3_bind_text(stmt, 1, projectPath, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
    var rows = [CodexConversation]()
    while sqlite3_step(stmt) == SQLITE_ROW {
      func text(_ i: Int32) -> String {
        sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? ""
      }
      let id = text(0)
      let cwd = text(1)
      let title = text(2)
      guard UUID(uuidString: id) != nil, cwd.hasPrefix("/"), projectPath.map({ isWithinProject(cwd, project: $0) }) ?? true else {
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
