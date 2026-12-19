import AppKit
import SwiftTerm
import SwiftUI

private let mint = Color(red: 0.35, green: 0.89, blue: 0.77)
private let surface = Color(nsColor: .controlBackgroundColor)
private struct Edit: Identifiable {
  let id = UUID()
  let title: String
  var name = ""
  var apply: (String) -> Void
}

struct MainView: View {
  @EnvironmentObject var store: WorkspaceStore
  @State private var edit: Edit?
  @State private var removal: UUID?
  @State private var groupRemoval = false
  @State private var showingSettings = false
  @State private var showingAgyHelp = false
  @State private var showingWelcome = false
  @State private var activeMemberID: UUID?
  var body: some View {
    HStack(spacing: 0) {
      sidebar
      Divider()
      VStack(spacing: 0) {
        if let problem = store.issue { Text(problem).foregroundStyle(.orange).padding() }
        if let id = activeMemberID, let member = store.member(id) {
          MemberTerminalView(member: member, session: store.memberSession(member.id)).id(member.id)
        } else if let p = store.project {
          ProjectView(project: p, session: store.session(p.id)).id(p.id)
        } else {
          VStack(spacing: 18) {
            Image(systemName: "rectangle.3.group").font(.system(size: 56, weight: .light))
              .foregroundStyle(mint)
            Text(label("어떤 작업부터 시작할까요?", "Where would you like to start?")).font(.largeTitle.bold())
            Text(
              label(
                "그룹과 프로젝트를 만든 뒤 작업할 폴더를 연결하세요.",
                "Add a project to a group, then choose a working folder.")
            ).foregroundStyle(.secondary)
            if let g = store.groups.first {
              Button(label("프로젝트 추가", "Add Project")) { newProject(g.id) }
            } else {
              Button(label("첫 그룹 만들기", "Create Your First Group")) { newGroup() }.buttonStyle(
                .borderedProminent
              ).controlSize(.large)
            }
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }.tint(mint).frame(minWidth: 940, minHeight: 620)
      .background(Color(nsColor: .windowBackgroundColor))
      .sheet(item: $edit) { item in NameSheet(edit: item) }
      .sheet(isPresented: $showingSettings) { PreferencesView().environmentObject(store) }
      .sheet(isPresented: $showingAgyHelp) { AgyHelpView() }
      .sheet(isPresented: $showingWelcome) { WelcomeView().environmentObject(store) }
      .onAppear { showingWelcome = !store.preferences.onboardingComplete }
      .alert(
        groupRemoval
          ? label("그룹을 삭제할까요?", "Remove this group?")
          : label("프로젝트를 삭제할까요?", "Remove this project?"),
        isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })
      ) {
        Button(label("취소", "Cancel"), role: .cancel) {}
        Button(label("삭제", "Remove"), role: .destructive) {
          if let id = removal { store.remove(id) }
        }
      } message: {
        Text(
          groupRemoval
            ? label(
              "프로젝트는 미분류로 옮깁니다. 폴더와 파일은 유지됩니다.", "Projects move to Unassigned. Files stay in place."
            ) : label("폴더와 대화 원본은 그대로 남습니다.", "Files and original conversations stay in place."))
      }
  }
  private func newGroup() {
    edit = Edit(title: label("새 그룹", "New Group"), apply: { store.addGroup($0) })
  }
  private func newProject(_ id: UUID) {
    edit = Edit(title: label("새 프로젝트", "New Project"), apply: { store.addProject($0, group: id) })
  }
  private func actions(_ id: UUID, _ name: String, group: Bool) -> some View {
    Menu {
      if !group { Button(label("즐겨찾기 전환", "Toggle Favorite")) { store.toggleFavorite(id) } }
      Button(label("이름 변경", "Rename")) {
        edit = Edit(
          title: label("이름 변경", "Rename"), name: name, apply: { store.rename(id, to: $0) })
      }
      Button(label("삭제", "Remove"), role: .destructive) {
        groupRemoval = group
        removal = id
      }
      .disabled(!group && store.session(id).terminal != nil)
    } label: {
      Image(systemName: "ellipsis")
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
  }
  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: "terminal.fill").foregroundStyle(mint).font(.title)
          Text("All La").font(.title.bold()).fixedSize(horizontal: true, vertical: false)
          Text("PUBLIC").font(.caption.bold()).foregroundStyle(mint).padding(.horizontal, 5).padding(.vertical, 4).background(
            mint.opacity(0.1), in: RoundedRectangle(cornerRadius: 5)).fixedSize()
          Spacer(minLength: 0)
        }.fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 6) {
        Button { showingSettings = true } label: { Image(systemName: "gearshape") }
          .help(label("설정", "Settings"))
        Button { showingAgyHelp = true } label: { Image(systemName: "questionmark.circle") }
          .help(label("agy 로그인 안내", "agy sign-in help"))
        Button { showingWelcome = true } label: { Text(label("시작 및 가져오기", "Setup & Import")).lineLimit(1).fixedSize() }
          .accessibilityLabel(label("시작 및 가져오기 다시 열기", "Reopen setup and import"))
          .help(label("시작 및 가져오기", "Start and import"))
          .controlSize(.small).fixedSize()
        Button {
          newGroup()
        } label: {
          Image(systemName: "plus").font(.headline)
        }.help(label("새 그룹", "New Group"))
        Spacer(minLength: 0)
        }
      }
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          ForEach(store.groups) { g in
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Image(systemName: "folder.fill").foregroundStyle(mint)
                Text(g.name).font(.headline).lineLimit(1)
                Spacer()
                if g.unassigned != true { actions(g.id, g.name, group: true) }
              }
              ForEach(g.projects) { p in
                HStack {
                  Button {
                    activeMemberID = nil
                    store.select(p.id)
                  } label: {
                    HStack {
                      Image(systemName: "terminal")
                      Text(p.name).lineLimit(1)
                      Spacer()
                    }.contentShape(Rectangle())
                  }.buttonStyle(.plain)
                  actions(p.id, p.name, group: false)
                }.padding(9).background(
                  p.id == store.selectedProject ? mint.opacity(0.14) : Color.clear,
                  in: RoundedRectangle(cornerRadius: 8))
              }
              Button {
                newProject(g.id)
              } label: {
                Label(label("새 프로젝트", "New Project"), systemImage: "plus")
              }.buttonStyle(.plain).foregroundStyle(.secondary).padding(8)
            }
          }
          if !store.groups.flatMap(\.projects).filter(\.favorite).isEmpty {
            VStack(alignment: .leading, spacing: 5) {
              Text(label("즐겨찾기", "Favorites")).font(.headline)
              ForEach(store.groups.flatMap(\.projects).filter(\.favorite)) { p in Button { activeMemberID = nil; store.select(p.id) } label: { Label(p.name, systemImage: "star.fill") }.buttonStyle(.plain) }
            }
          }
          if !store.organizations.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
              Text(label("조직과 전용 터미널", "Organization terminals")).font(.headline)
              ForEach(store.organizations) { org in
                Text(org.name).font(.caption).foregroundStyle(.secondary)
                ForEach(org.members) { member in Button { activeMemberID = member.id; store.select(nil) } label: { Label("\(member.name) · \(roleName(member.role))", systemImage: "person.crop.circle") }.buttonStyle(.plain) }
              }
            }
          }
        }
      }
      Button {
        newGroup()
      } label: {
        Label(label("그룹 만들기", "New Group"), systemImage: "folder.badge.plus")
      }.buttonStyle(.plain).foregroundStyle(mint)
    }.padding(20).frame(width: 260).background(Color(nsColor: .underPageBackgroundColor))
  }
  private func roleName(_ role: TeamRole) -> String { switch role { case .lead: return label("팀장", "Lead"); case .pl: return "PL"; case .member: return label("팀원", "Member") } }
}

private struct AgyHelpView: View {
  @Environment(\.dismiss) private var dismiss
  var body: some View { VStack(alignment: .leading, spacing: 16) {
    Text(label("agy 수동 로그인", "agy manual sign-in")).font(.title2.bold())
    Text(label("이 앱은 로그인 정보를 입력하거나 인증을 시작하지 않습니다. 터미널에서 agy가 설치되어 있는지 확인한 뒤, 해당 도구가 안내하는 로그인 명령을 직접 실행하세요. 로그인 화면과 자격 증명은 agy가 관리합니다.", "This app never enters credentials or starts authentication. In a terminal, confirm that agy is installed, then run the sign-in command shown by that tool. agy manages its own browser page and credentials."))
    Text(label("계정 전환, 자동 로그인, 인증 자료 복사는 지원하지 않습니다.", "Account switching, automatic sign-in, and copying credentials are not supported.")).foregroundStyle(.secondary)
    HStack { Spacer(); Button(label("닫기", "Close")) { dismiss() } }
  }.padding(24).frame(width: 520) }
}

private struct NameSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State var edit: Edit
  var body: some View {
    let name = edit.name.trimmingCharacters(in: .whitespacesAndNewlines)
    VStack(alignment: .leading, spacing: 18) {
      Text(edit.title).font(.title2.bold())
      TextField(label("이름", "Name"), text: $edit.name).textFieldStyle(.roundedBorder)
      HStack {
        Spacer()
        Button(label("취소", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(label("저장", "Save")) {
          edit.apply(name)
          dismiss()
        }.keyboardShortcut(.defaultAction).disabled(name.isEmpty || name.count > 80)
      }
    }.padding(24).frame(width: 420)
  }
}

private struct PreferencesView: View {
  @EnvironmentObject var store: WorkspaceStore
  @Environment(\.dismiss) private var dismiss
  @State private var appearance: Appearance = .system
  @State private var fontSize = 13.0
  @State private var profiles = [TerminalProfile]()
  @State private var organizationName = ""
  @State private var memberName = ""
  @State private var memberRole: TeamRole = .member
  @State private var selectedOrganization: UUID?
  @State private var selectedProject: UUID?
  @State private var selectedProfile: UUID?
  @State private var editingOrganization: Organization?
  @State private var editingMember: TeamMember?
  @State private var removingOrganization: UUID?
  var body: some View {
    ScrollView { VStack(alignment: .leading, spacing: 18) {
      Text(label("설정", "Settings")).font(.title2.bold())
      Picker(label("모양", "Appearance"), selection: $appearance) {
        Text(label("시스템", "System")).tag(Appearance.system)
        Text(label("밝게", "Light")).tag(Appearance.light)
        Text(label("어둡게", "Dark")).tag(Appearance.dark)
      }
      HStack { Text(label("터미널 글꼴 크기", "Terminal font size")); Slider(value: $fontSize, in: 10...24, step: 1); Text("\(Int(fontSize))") }
      Text(label("전용 프로필", "Dedicated profiles")).font(.headline)
      ForEach($profiles) { $profile in
        HStack {
          TextField(label("이름", "Name"), text: $profile.name).frame(width: 120)
          Text(profile.agent == .codex ? "Codex" : "Claude").frame(width: 110, alignment: .leading)
          if profile.agent == .codex {
            Picker(label("권한", "Permission"), selection: $profile.permission) {
              Text(label("요청 시", "On request")).tag(PermissionMode.onRequest)
              Text(label("전체 접근", "Full access")).tag(PermissionMode.fullAccess)
            }.frame(width: 160)
          } else { Text(label("권한 상승 없음", "No elevation")).frame(width: 160, alignment: .leading).foregroundStyle(.secondary) }
        }
      }
      Divider()
      Text(label("조직과 팀원", "Organization and members")).font(.headline)
      HStack {
        TextField(label("조직 이름", "Organization name"), text: $organizationName)
        Button(label("조직 추가", "Add organization")) { store.addOrganization(organizationName.trimmingCharacters(in: .whitespacesAndNewlines)); organizationName = "" }.disabled(organizationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      ForEach(store.organizations) { organization in
        VStack(alignment: .leading) {
          HStack { Text(organization.name).font(.subheadline.bold()); Spacer(); Button(label("편집", "Edit")) { editingOrganization = organization }; Button(label("삭제", "Remove"), role: .destructive) { removingOrganization = organization.id }.disabled(organization.members.contains { store.memberSession($0.id).terminal != nil }) }
          ForEach(organization.members) { member in
            HStack { Text("\(member.name) · \(member.role.rawValue)"); Spacer(); Button(label("편집", "Edit")) { editingMember = member }.disabled(store.memberSession(member.id).terminal != nil); Button(label("삭제", "Remove"), role: .destructive) { store.removeMember(member.id) }.disabled(store.memberSession(member.id).terminal != nil) }
          }
        }
      }
      if !store.organizations.isEmpty {
        HStack {
          TextField(label("팀원 이름", "Member name"), text: $memberName)
          Picker(label("역할", "Role"), selection: $memberRole) { ForEach(TeamRole.allCases) { Text($0.rawValue).tag($0) } }.frame(width: 100)
          Picker(label("조직", "Organization"), selection: $selectedOrganization) { Text("—").tag(UUID?.none); ForEach(store.organizations) { Text($0.name).tag(UUID?.some($0.id)) } }.frame(width: 120)
          Picker(label("프로젝트", "Project"), selection: $selectedProject) { Text("—").tag(UUID?.none); ForEach(store.groups.flatMap(\.projects)) { Text($0.name).tag(UUID?.some($0.id)) } }.frame(width: 120)
          Picker(label("프로필", "Profile"), selection: $selectedProfile) { Text(label("로컬", "Local")).tag(UUID?.none); ForEach(store.profiles) { Text($0.name).tag(UUID?.some($0.id)) } }.frame(width: 110)
          Button(label("팀원 추가", "Add member")) { if let organization = selectedOrganization { store.addMember(memberName.trimmingCharacters(in: .whitespacesAndNewlines), role: memberRole, organization: organization, project: selectedProject, profileID: selectedProfile); memberName = "" } }.disabled(memberName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedOrganization == nil)
        }
      }
      Text(label("프로필 엔진은 고정됩니다. 각 프로필은 앱 지원 폴더의 다른 디렉터리를 쓰며, 전체 접근은 직접 선택한 새 Codex 터미널에만 적용됩니다.", "Profile engines are fixed. Each uses a separate app-support directory, and full access is passed only to a new Codex terminal when you select it.")).font(.caption).foregroundStyle(.secondary)
      HStack { Spacer(); Button(label("취소", "Cancel")) { dismiss() }; Button(label("저장", "Save")) { store.updatePreferences(appearance: appearance, fontSize: fontSize, profiles: profiles); dismiss() }.keyboardShortcut(.defaultAction) }
    }.padding(24) }.frame(width: 820, height: 680)
      .onAppear { appearance = store.preferences.appearance; fontSize = store.preferences.fontSize; profiles = store.profiles; selectedOrganization = store.organizations.first?.id }
      .alert(label("조직을 삭제할까요?", "Remove this organization?"), isPresented: Binding(get: { removingOrganization != nil }, set: { if !$0 { removingOrganization = nil } })) { Button(label("취소", "Cancel"), role: .cancel) {}; Button(label("삭제", "Remove"), role: .destructive) { if let id = removingOrganization { store.removeOrganization(id) } } } message: { Text(label("열려 있는 팀원 터미널이 없을 때만 삭제할 수 있습니다.", "Deletion is blocked while a member terminal is open.")) }
      .sheet(item: $editingOrganization) { org in OrganizationEditor(organization: org) }
      .sheet(item: $editingMember) { member in MemberEditor(member: member) }
  }
}

private struct OrganizationEditor: View {
  @EnvironmentObject var store: WorkspaceStore; @Environment(\.dismiss) private var dismiss; let organization: Organization; @State private var name = ""
  var body: some View { VStack(spacing: 16) { Text(label("조직 편집", "Edit organization")).font(.title2); TextField(label("이름", "Name"), text: $name); HStack { Button(label("취소", "Cancel")) { dismiss() }; Button(label("저장", "Save")) { store.updateOrganization(organization.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines)); dismiss() }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) } }.padding(24).frame(width: 360).onAppear { name = organization.name } }
}
private struct MemberEditor: View {
  @EnvironmentObject var store: WorkspaceStore; @Environment(\.dismiss) private var dismiss; let member: TeamMember; @State private var name = ""; @State private var role: TeamRole = .member; @State private var project: UUID?; @State private var profile: UUID?
  var body: some View { VStack(spacing: 14) { Text(label("팀원 편집", "Edit member")).font(.title2); TextField(label("이름", "Name"), text: $name); Picker(label("역할", "Role"), selection: $role) { ForEach(TeamRole.allCases) { Text($0.rawValue).tag($0) } }; Picker(label("프로젝트", "Project"), selection: $project) { Text("—").tag(UUID?.none); ForEach(store.groups.flatMap(\.projects)) { Text($0.name).tag(UUID?.some($0.id)) } }; Picker(label("프로필", "Profile"), selection: $profile) { Text(label("로컬", "Local")).tag(UUID?.none); ForEach(store.profiles) { Text($0.name).tag(UUID?.some($0.id)) } }; HStack { Button(label("취소", "Cancel")) { dismiss() }; Button(label("저장", "Save")) { store.updateMember(member.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), role: role, project: project, profileID: profile); dismiss() } } }.padding(24).frame(width: 400).onAppear { name = member.name; role = member.role; project = member.projectIDs.first; profile = member.profileID } }
}

private struct MemberTerminalView: View {
  let member: TeamMember
  @ObservedObject var session: TerminalSession
  @EnvironmentObject var store: WorkspaceStore
  @State private var closing = false
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("\(member.name) · \(member.role.rawValue)").font(.title2.bold())
      if let project = member.projectIDs.compactMap({ store.project($0) }).first, let folder = project.folder {
        Text(folder).font(.caption).foregroundStyle(.secondary)
        if let profile = store.profile(member.profileID) {
          Text("\(profile.name) · \(profile.agent == .codex ? "Codex" : "Claude")").font(.caption).foregroundStyle(.secondary)
          if profile.agent == .codex && profile.permission == .fullAccess { Text(label("전체 접근: 이 새 터미널에 적용", "Full access: applies to this new terminal")).font(.caption.weight(.semibold)).foregroundStyle(.orange) }
        } else if member.profileID != nil { Text(label("전용 프로필을 찾지 못했습니다. 터미널을 열지 않습니다.", "Dedicated profile unavailable. No terminal will open.")).font(.caption).foregroundStyle(.orange) }
        if let terminal = session.terminal { VStack { HStack { Spacer(); Button(label("터미널 종료", "Close Terminal")) { closing = true } }; TerminalHost(terminal: terminal).id(ObjectIdentifier(terminal)) } }
        else { Button(label("전용 터미널 열기", "Open dedicated terminal")) {
          if member.profileID != nil { guard let profile = store.profileForMemberLaunch(member) else { return }; session.open(folder: folder, profile: profile, profileDirectory: store.profileDirectory(for: profile), fontSize: store.preferences.fontSize) }
          else { session.open(folder: folder, fontSize: store.preferences.fontSize) }
        }.buttonStyle(.borderedProminent) }
      } else { Text(label("연결된 프로젝트와 폴더를 먼저 설정하세요.", "Assign a project with a working folder first.")).foregroundStyle(.secondary) }
    }.padding(24).alert(label("팀원 터미널을 종료할까요?", "End this member terminal?"), isPresented: $closing) { Button(label("취소", "Cancel"), role: .cancel) {}; Button(label("종료", "End Session"), role: .destructive) { session.terminal?.terminate() } } message: { Text(label("진행 중인 작업이 중단될 수 있습니다.", "Running tasks may be interrupted.")) }
  }
}

private struct ProjectView: View {
  let project: Project
  @ObservedObject var session: TerminalSession
  @EnvironmentObject var store: WorkspaceStore
  @State private var closing = false
  @State private var search = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        VStack(alignment: .leading, spacing: 6) {
          Text(project.name).font(.title2.bold()).lineLimit(1)
          Text(project.folder ?? label("연결된 폴더 없음", "No linked folder")).font(.caption)
            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        Spacer()
        Picker(label("프로필", "Profile"), selection: Binding(get: { project.profileID }, set: { store.setProfile($0) })) {
          Text(label("로컬 셸", "Local shell")).tag(UUID?.none)
          ForEach(store.profiles) { profile in Text(profile.name).tag(UUID?.some(profile.id)) }
        }.frame(maxWidth: 160).disabled(session.terminal != nil)
        if let profile = store.profile(project.profileID),
          profile.agent == .codex, profile.permission == .fullAccess
        {
          Text(label("전체 접근: 이 새 터미널에 적용", "Full access: applies to this new terminal"))
            .font(.caption.weight(.semibold)).foregroundStyle(.orange)
        }
        Button(label("폴더 선택", "Choose Folder")) {
          let panel = NSOpenPanel()
          panel.canChooseFiles = false
          panel.canChooseDirectories = true
          panel.allowsMultipleSelection = false
          if panel.runModal() == .OK, let url = panel.url { store.setFolder(url) }
        }.disabled(session.terminal != nil)
        if session.terminal != nil {
          Button(label("터미널 종료", "Close Terminal")) { closing = true }
        } else {
          Button(label("터미널 열기", "Open Terminal")) {
            if let path = project.folder {
              if project.profileID != nil {
                guard let profile = store.profileForLaunch(project) else { return }
                session.open(folder: path, profile: profile, profileDirectory: store.profileDirectory(for: profile), fontSize: store.preferences.fontSize)
              } else {
                session.open(folder: path, fontSize: store.preferences.fontSize)
              }
            }
          }.buttonStyle(.borderedProminent).disabled(project.folder == nil)
        }
      }
      if let term = session.terminal {
        TerminalHost(terminal: term).id(ObjectIdentifier(term)).onAppear {
          DispatchQueue.main.async { term.window?.makeFirstResponder(term) }
        }
      } else {
        VStack(spacing: 16) {
          Image(systemName: "terminal").font(.largeTitle).foregroundStyle(mint)
          Text(session.message).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(
          surface, in: RoundedRectangle(cornerRadius: 14))
      }
      history
    }.padding(24)
      .alert(label("작업 중인 터미널을 종료할까요?", "End this terminal session?"), isPresented: $closing) {
        Button(label("취소", "Cancel"), role: .cancel) {}
        Button(label("종료", "End Session"), role: .destructive) { session.terminal?.terminate() }
      } message: {
        Text(label("진행 중인 작업이 중단될 수 있습니다.", "Running tasks may be interrupted."))
      }
  }
  private var history: some View {
    VStack(alignment: .leading, spacing: 10) {
      Toggle(
        label("이 프로젝트의 로컬 Codex 대화 조회 허용", "Allow local Codex history for this project"),
        isOn: $store.historyConsent
      ).toggleStyle(.switch).disabled(project.folder == nil || project.profileID != nil)
      if project.profileID != nil {
        Text(label("전용 프로필은 기본 Codex 대화 데이터에 접근하지 않습니다.", "Dedicated profiles do not access the default Codex history database.")).font(.caption).foregroundStyle(.secondary)
      } else if store.historyConsent {
        HStack {
          TextField(label("대화 제목 검색", "Search by title"), text: $search).textFieldStyle(
            .roundedBorder)
          Button(label("새로고침", "Refresh")) { store.loadHistory() }
        }
        if store.history.isEmpty {
          Text(label("이 폴더에서 읽을 수 있는 대화가 없습니다.", "No readable history for this folder."))
            .foregroundStyle(.secondary)
        } else {
          ScrollView {
            LazyVStack {
              ForEach(
                store.history.filter {
                  search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
                }
              ) { row in
                HStack {
                  Toggle("", isOn: Binding(get: { project.handoffs.contains { $0.id == row.id } }, set: { store.setHandoff(row, included: $0) }))
                    .labelsHidden().help(label("이 대화를 인계 기록에 포함", "Include this conversation in the handoff record"))
                  Text(row.title).lineLimit(1)
                  Spacer()
                  Text(row.updated, style: .date).font(.caption).foregroundStyle(.secondary)
                  Button(label("이어가기", "Resume")) {
                    guard store.historyConsent, store.history.contains(row),
                      project.profileID == nil,
                      let path = project.folder,
                      CodexHistory.isWithinProject(row.folder, project: path)
                    else { return }
                    session.open(folder: row.folder, fontSize: store.preferences.fontSize, resume: row.id)
                  }.disabled(session.terminal != nil || project.profileID != nil)
                }
              }
            }
          }.frame(maxHeight: 130)
        }
      } else {
        Text(
          label(
            "허용하면 이 폴더와 하위 폴더의 대화 목록을 읽습니다. 프로젝트를 전환하면 꺼집니다.",
            "Includes subfolders. Switching projects turns access off.")
        ).font(.caption).foregroundStyle(.secondary)
      }
      if project.profileID == nil && !project.handoffs.isEmpty {
        Divider()
        Text(label("선택한 인계 기록", "Selected handoff record")).font(.headline)
        ScrollView {
          LazyVStack(alignment: .leading) { ForEach(project.handoffs) { handoff in
          HandoffRow(handoff: handoff, unavailableReason: store.handoffResumeReason(handoff, for: project), resume: {
            guard let row = store.resumableConversation(handoff, for: project) else { return }
            session.open(folder: row.folder, fontSize: store.preferences.fontSize, resume: row.id)
          }) { store.updateHandoffSummary(handoff, summary: $0) }
          } }
        }.frame(maxHeight: 190)
        Text(label("선택하지 않은 대화는 프로젝트에 저장하거나 다시 표시하지 않습니다. 요약은 사용자가 직접 적은 내용만 새 대화에서 참고할 수 있습니다.", "Unselected conversations are neither stored in this project nor shown again. Only a summary you write can be used as context in a new conversation.")).font(.caption).foregroundStyle(.secondary)
      }
    }.padding(16).background(surface, in: RoundedRectangle(cornerRadius: 12))
  }
}

private struct HandoffRow: View {
  let handoff: ConversationHandoff
  let unavailableReason: String?
  var resume: () -> Void
  var save: (String) -> Void
  @State private var summary = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(handoff.title).font(.subheadline); Spacer()
        Button(label("요약 복사", "Copy summary")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(summary, forType: .string) }.disabled(summary.isEmpty)
        Button(label("이 대화 이어가기", "Resume this conversation"), action: resume).disabled(unavailableReason != nil)
      }
      if let unavailableReason { Text(unavailableReason).font(.caption).foregroundStyle(.secondary) }
      TextField(label("새 대화에 전달할 직접 작성 요약", "Your written summary for a new conversation"), text: $summary, axis: .vertical)
        .textFieldStyle(.roundedBorder).onAppear { summary = handoff.summary }.onChange(of: summary) { save($0) }
    }
  }
}

private struct WelcomeView: View {
  @EnvironmentObject var store: WorkspaceStore
  @Environment(\.dismiss) private var dismiss
  @State private var choice: Int = 0
  @State private var conversations = [CodexConversation]()
  @State private var selected = Set<String>()
  @State private var password = ""
  @State private var pendingTransfer: TransferWorkspace?
  @State private var transferMessage: String?
  @State private var loading = false
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(label("All La 시작하기", "Get started with All La")).font(.title.bold())
      Text(label("이 Mac의 대화는 명시적으로 허용하고 개별 선택한 항목만 프로젝트 인계 기록에 남습니다. 로그인과 권한은 각 CLI에서 관리합니다.", "This Mac's conversation metadata is read only after explicit permission, and only conversations you select are kept as project handoffs. Each CLI manages its own login and permissions."))
      Picker(label("시작 방법", "Start with"), selection: $choice) {
        Text(label("이 Mac의 대화", "This Mac's conversations")).tag(0)
        Text(label("다른 Mac 백업 가져오기", "Import a backup from another Mac")).tag(1)
        Text(label("새로 시작", "Start fresh")).tag(2)
      }.pickerStyle(.radioGroup)
      if choice == 0 { localConversations }
      if choice == 1 { transfer }
      if choice == 2 {
        Text(label("빈 그룹과 프로젝트를 직접 만들 수 있습니다. 대화, 인증, 권한은 가져오지 않습니다.", "Create an empty group and project yourself. No conversations, credentials, or permissions are imported.")).foregroundStyle(.secondary)
      }
      HStack { Spacer(); Button(label("나중에", "Not now")) { dismiss() }; Button(choice == 2 ? label("새로 시작", "Start fresh") : label("닫기", "Close")) { finish() }.keyboardShortcut(.defaultAction) }
    }.padding(28).frame(width: 640, height: choice == 0 && !conversations.isEmpty ? 620 : nil)
  }
  private func finish() { store.completeOnboarding(); dismiss() }
  private var localConversations: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(store.codexIsInstalled
        ? label("Codex가 설치되어 있습니다. 허용할 때만 기본 로컬 DB의 제목·작업 경로를 읽습니다.", "Codex is installed. Only after permission, All La reads titles and working paths from the default local database.")
        : label("Codex CLI를 찾지 못했습니다. 설치 후 다시 열거나 새 작업으로 시작할 수 있습니다.", "Codex CLI was not found. Install it and return here, or start a new workspace."))
        .foregroundStyle(.secondary)
      HStack {
        Button(label("대화 목록 허용 및 보기", "Allow and show conversations")) {
          conversations = store.availableCodexConversations(); loading = true
        }.disabled(!store.codexIsInstalled)
        if loading { Text("\(conversations.count)") .foregroundStyle(.secondary) }
      }
      if !store.codexIsInstalled {
        Link(label("Codex 설치 안내 열기", "Open Codex installation guide"), destination: URL(string: "https://developers.openai.com/codex/cli/")!)
      }
      if loading {
        Text(label("체크한 대화만 저장합니다. 행마다 추천 그룹과 프로젝트가 작업 경로에서 자동으로 정해집니다.", "Only checked conversations are saved. Suggested groups and projects come from each working path.")).font(.caption).foregroundStyle(.secondary)
        List(conversations, selection: $selected) { row in
          VStack(alignment: .leading) {
            Text(row.title).lineLimit(1)
            Text("\(URL(fileURLWithPath: row.folder).deletingLastPathComponent().lastPathComponent) / \(URL(fileURLWithPath: row.folder).lastPathComponent)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
          }.tag(row.id)
        }.frame(height: 250)
        Button(label("선택한 대화 가져오기", "Import selected conversations")) {
          if store.importConversations(conversations.filter { selected.contains($0.id) }) { finish() }
        }.disabled(selected.isEmpty)
      }
    }
  }
  private var transfer: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(label("백업에는 그룹, 프로젝트, 선택한 대화의 제목과 직접 작성한 요약만 들어갑니다. 대화 원문, 인증, 동의, 권한, 절대 경로는 제외됩니다. 제목과 요약에도 민감정보를 쓰지 마세요.", "A backup contains groups, projects, and selected conversation titles with your written summaries only. It excludes bodies, authentication, consent, permissions, and absolute paths. Do not put sensitive information in titles or summaries.")).foregroundStyle(.secondary)
      Text("\(label("내보내기 전 미리보기", "Preview before export")): \(store.groups.count) \(label("개 그룹", "groups")), \(store.groups.flatMap(\.projects).count) \(label("개 프로젝트", "projects"))").font(.caption)
      ScrollView { LazyVStack(alignment: .leading, spacing: 4) {
        ForEach(store.transferData().groups, id: \.name) { group in
          Text(group.name).font(.caption.bold())
          ForEach(group.projects, id: \.id) { project in
            Text("  \(project.name) · \(project.folderHint ?? label("폴더 미연결", "unlinked"))").font(.caption)
            ForEach(project.handoffs, id: \.id) { handoff in Text("    \(handoff.title) — \(handoff.summary)").font(.caption2).lineLimit(2) }
          }
        }
        ForEach(store.transferData().settings?.organizations ?? [], id: \.name) { org in Text("\(org.name): \(org.members.map(\.name).joined(separator: ", "))").font(.caption) }
      }}.frame(maxHeight: 120).padding(6).background(surface, in: RoundedRectangle(cornerRadius: 6))
      SecureField(label("백업 암호", "Backup password"), text: $password)
      HStack {
        Button(label("백업 내보내기", "Export backup")) { exportBackup() }.disabled(password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Button(label("백업 파일 열기", "Open backup file")) { openBackup() }.disabled(password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      if let transfer = pendingTransfer {
        Text(label("미리보기: \(transfer.groups.count)개 그룹", "Preview: \(transfer.groups.count) groups"))
        ScrollView { LazyVStack(alignment: .leading, spacing: 3) { ForEach(transfer.groups, id: \.name) { group in Text(group.name).font(.caption.bold()); ForEach(group.projects, id: \.id) { project in Text("  \(project.name) · \(project.folderHint ?? label("폴더 미연결", "unlinked"))").font(.caption); ForEach(project.handoffs, id: \.id) { handoff in Text("    \(handoff.title) — \(handoff.summary)").font(.caption2).lineLimit(2) } } }; ForEach(transfer.settings?.organizations ?? [], id: \.name) { org in Text("\(org.name): \(org.members.map(\.name).joined(separator: ", "))").font(.caption) } } }.frame(maxHeight: 120).padding(6).background(surface, in: RoundedRectangle(cornerRadius: 6))
        Text(label("같은 안정 ID의 프로젝트는 중복하지 않고 병합합니다. 인증·토큰·권한·동의는 백업에 없으며 복원하지 않습니다.", "Projects with the same stable ID are merged without duplication. Authentication, tokens, permissions, and consent are neither in the backup nor restored.")).font(.caption).foregroundStyle(.secondary)
        Button(label("폴더를 다시 연결하고 병합", "Reconnect folders and merge")) { reconnectAndMerge(transfer) }
      }
      if let transferMessage { Text(transferMessage).foregroundStyle(.orange) }
    }
  }
  private func exportBackup() {
    let panel = NSSavePanel(); panel.nameFieldStringValue = "AllLa-backup.allla"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do { try EncryptedTransfer.seal(store.transferData(), password: password).write(to: url, options: .atomic); transferMessage = label("암호화된 백업을 저장했습니다.", "Encrypted backup saved.") }
    catch { transferMessage = label("백업을 저장하지 못했습니다. 기존 파일은 변경하지 않았습니다.", "Could not save the backup. Existing files were unchanged.") }
  }
  private func openBackup() {
    let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 10 * 1024 * 1024 else { throw TransferError.malformed }
      let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
      let data = try handle.read(upToCount: 10 * 1024 * 1024 + 1) ?? Data()
      guard data.count <= 10 * 1024 * 1024 else { throw TransferError.malformed }
      pendingTransfer = try EncryptedTransfer.open(data, password: password); transferMessage = nil
    }
    catch { pendingTransfer = nil; transferMessage = label("암호가 맞지 않거나 백업이 손상되었습니다. 원본 파일은 바꾸지 않았습니다.", "The password is wrong or the backup is damaged. The original file was not changed.") }
  }
  private func reconnectAndMerge(_ transfer: TransferWorkspace) {
    let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let root = panel.url else { return }
    do { try store.mergeTransfer(transfer, reconnectingUnder: root); transferMessage = label("백업을 병합했습니다. 연결할 수 없는 경로는 비어 있는 상태로 보존됩니다.", "Backup merged. Paths that cannot be safely reconnected are kept unlinked."); pendingTransfer = nil }
    catch { transferMessage = label("백업을 병합하지 못했습니다. 현재 작업 목록은 유지됩니다.", "Could not merge the backup. The current workspace was kept.") }
  }
}
