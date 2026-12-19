import XCTest
@testable import AllLaPublic

final class TransferRoundTripTests: XCTestCase {
  private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    return root
  }

  func testEncryptedTransferRoundTripPreservesPortableDataAndMergesSameID() async throws {
    let sourceRoot = try temporaryRoot()
    let targetRoot = try temporaryRoot()
    let reconnectRoot = try temporaryRoot()
    try FileManager.default.createDirectory(at: reconnectRoot.appendingPathComponent("existing"), withIntermediateDirectories: true)
    let archive = sourceRoot.appendingPathComponent("portable.allla")

    let sealed: Data = try await MainActor.run {
      let source = WorkspaceStore(root: sourceRoot.appendingPathComponent("store"))
      source.addGroup("연구")
      let group = try XCTUnwrap(source.groups.first?.id)
      source.addProject("있는 폴더", group: group)
      let existingID = try XCTUnwrap(source.selectedProject)
      source.setFolder(URL(fileURLWithPath: "/synthetic/existing"))
      let row = CodexConversation(id: UUID().uuidString, title: "선택한 대화", folder: "/synthetic/existing", updated: .now)
      source.setHandoff(row, included: true)
      source.updateHandoffSummary(try XCTUnwrap(source.project?.handoffs.first), summary: "한글 요약")
      source.toggleFavorite(existingID)
      source.addProject("없는 폴더", group: group)
      source.setFolder(URL(fileURLWithPath: "/synthetic/missing"))
      source.addOrganization("팀")
      source.addMember("담당", role: .pl, organization: try XCTUnwrap(source.organizations.first?.id), project: existingID, profileID: nil)
      source.updatePreferences(appearance: .dark, fontSize: 18)
      let data = try EncryptedTransfer.seal(source.transferData(), password: "correct password", salt: Data(repeating: 9, count: 16))
      try data.write(to: archive, options: .atomic)
      return data
    }

    let opened = try EncryptedTransfer.open(try Data(contentsOf: archive), password: "correct password")
    XCTAssertThrowsError(try EncryptedTransfer.open(sealed, password: "wrong password"))
    XCTAssertThrowsError(try EncryptedTransfer.open(Data("broken".utf8), password: "correct password"))

    try await MainActor.run {
      let target = WorkspaceStore(root: targetRoot.appendingPathComponent("store"))
      let before = try JSONEncoder().encode(target.groups)
      XCTAssertThrowsError(try target.mergeTransfer(try EncryptedTransfer.open(sealed, password: "wrong password")))
      XCTAssertEqual(try JSONEncoder().encode(target.groups), before)
      try target.mergeTransfer(opened, reconnectingUnder: reconnectRoot)
      XCTAssertEqual(target.groups.flatMap(\.projects).count, 2)
      XCTAssertEqual(target.preferences.appearance, .dark)
      XCTAssertEqual(target.preferences.fontSize, 18)
      XCTAssertEqual(target.organizations.first?.members.first?.role, .pl)
      let imported = try XCTUnwrap(target.groups.flatMap(\.projects).first { $0.name == "있는 폴더" })
      XCTAssertTrue(imported.favorite)
      XCTAssertNil(imported.profileID)
      XCTAssertEqual(imported.handoffs.first?.summary, "한글 요약")
      XCTAssertEqual(target.groups.flatMap(\.projects).first { $0.name == "없는 폴더" }?.folder, nil)

      var repeatTransfer = opened
      var project = try XCTUnwrap(repeatTransfer.groups.first?.projects.first { $0.name == "있는 폴더" })
      project.handoffs.append(.init(id: UUID().uuidString, title: "새 인계", folderHint: "existing", summary: "새 요약"))
      repeatTransfer.groups[0].projects[0] = project
      try target.mergeTransfer(repeatTransfer, reconnectingUnder: reconnectRoot)
      let merged = try XCTUnwrap(target.project(imported.id))
      XCTAssertEqual(merged.handoffs.count, 2)
      XCTAssertEqual(merged.handoffs.first { $0.title == "선택한 대화" }?.summary, "한글 요약")
      XCTAssertEqual(target.groups.flatMap(\.projects).count, 2)
      let restarted = WorkspaceStore(root: targetRoot.appendingPathComponent("store"))
      XCTAssertEqual(restarted.groups.flatMap(\.projects).count, 2)
      XCTAssertEqual(restarted.project(imported.id)?.handoffs.count, 2)
      XCTAssertTrue(restarted.organizations.first?.members.allSatisfy { $0.profileID == nil } ?? false)
    }
  }
}
