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
  var body: some View {
    HStack(spacing: 0) {
      sidebar
      Divider()
      VStack(spacing: 0) {
        if let problem = store.issue { Text(problem).foregroundStyle(.orange).padding() }
        if let p = store.project {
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
      HStack {
        Image(systemName: "terminal.fill").foregroundStyle(mint).font(.title)
        Text("All La").font(.title.bold())
        Text("PUBLIC").font(.caption.bold()).foregroundStyle(mint).padding(5).background(
          mint.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
        Spacer()
        Button { showingSettings = true } label: { Image(systemName: "gearshape") }
          .help(label("설정", "Settings"))
        Button { showingAgyHelp = true } label: { Image(systemName: "questionmark.circle") }
          .help(label("agy 로그인 안내", "agy sign-in help"))
        Button {
          newGroup()
        } label: {
          Image(systemName: "plus").font(.headline)
        }.help(label("새 그룹", "New Group"))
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
        }
      }
      Button {
        newGroup()
      } label: {
        Label(label("그룹 만들기", "New Group"), systemImage: "folder.badge.plus")
      }.buttonStyle(.plain).foregroundStyle(mint)
    }.padding(20).frame(width: 260).background(Color(nsColor: .underPageBackgroundColor))
  }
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
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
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
      Text(label("프로필 엔진은 고정됩니다. 각 프로필은 앱 지원 폴더의 다른 디렉터리를 쓰며, 전체 접근은 직접 선택한 새 Codex 터미널에만 적용됩니다.", "Profile engines are fixed. Each uses a separate app-support directory, and full access is passed only to a new Codex terminal when you select it.")).font(.caption).foregroundStyle(.secondary)
      HStack { Spacer(); Button(label("취소", "Cancel")) { dismiss() }; Button(label("저장", "Save")) { store.updatePreferences(appearance: appearance, fontSize: fontSize, profiles: profiles); dismiss() }.keyboardShortcut(.defaultAction) }
    }.padding(24).frame(width: 620).onAppear { appearance = store.preferences.appearance; fontSize = store.preferences.fontSize; profiles = store.profiles }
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
    }.padding(16).background(surface, in: RoundedRectangle(cornerRadius: 12))
  }
}
