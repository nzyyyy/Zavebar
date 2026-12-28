import AppKit
import CryptoKit
import SwiftUI
import Synchronization
import Testing
@testable import ZavebarKit

@MainActor
struct VaultTests {
    private final class Keys: Sendable {
        let values = Mutex<[String: SymmetricKey]>([:])
        func access() -> VaultAccess {
            VaultAccess(verify: { _ in true }, read: { id in self.values.withLock { $0[id] } },
                        add: { file in self.values.withLock { $0[file.keyID] = file.key } })
        }
    }

    @Test func placeholderHidesDuringPinyinAndReturnsOnCancellation() {
        _ = NSApplication.shared
        let editor = VaultTextInput.Editor(frame: NSRect(x: 0, y: 0, width: 180, height: 32))
        editor.placeholder = "输入内容"
        var value = ""
        editor.changed = { value = $0 }
        let selection = NSRange(location: NSNotFound, length: 0)
        let caret = NSRange(location: 2, length: 0)
        #expect(editor.showsPlaceholder)
        editor.setMarkedText("ni", selectedRange: caret, replacementRange: selection)
        #expect(editor.hasMarkedText())
        #expect(!editor.showsPlaceholder)
        #expect(value.isEmpty)

        editor.insertText("", replacementRange: selection)
        #expect(editor.showsPlaceholder)
        editor.setMarkedText("ni", selectedRange: caret, replacementRange: selection)
        editor.insertText("你", replacementRange: selection)
        #expect(!editor.showsPlaceholder)
        #expect(value == "你")
    }

    @Test func templatesAreOptionalAndNeverOverwriteSecrets() throws {
        #expect(VaultTemplate.allCases.count == 7)
        var entry = VaultEntry(title: "Server", fields: VaultTemplate.server.fields)
        entry.fields[3].value = "secret with spaces  "
        let onlyPassword = try entry.normalized()
        #expect(onlyPassword.fields.count == 1)
        #expect(onlyPassword.fields.first?.value == "secret with spaces  ")
        #expect(onlyPassword.subtitle == nil)
        entry.apply(.api)
        #expect(entry.fields.first == onlyPassword.fields.first)
        entry.apply(.blank)
        #expect(entry == onlyPassword)
        let copy = entry.emptyCopy()
        #expect(copy.id != entry.id && copy.title.isEmpty)
        #expect(copy.fields[0].hidden && copy.fields[0].value.isEmpty && copy.fields[0].id != entry.fields[0].id)
        #expect(throws: VaultError.missing) { try copy.normalized() }
    }

    @Test func legacyHeadingsBecomeStableGroupsAcrossBackupAndLayoutReuse() throws {
        let login = VaultField("Login", .heading)
        let api = VaultField("API", .heading)
        var account = VaultField("Account", summary: true)
        account.value = "alice"
        var secret = VaultField("Token", hidden: true)
        secret.value = "not-searchable"
        let old = try VaultFile.create(entries: [VaultEntry(title: "Demo", fields: [account, login, secret, api])])
        let restored = try VaultFile.open(old.encrypted, lookup: { _ in old.key })
        var entry = try #require(restored.entries.first)
        #expect(entry.groups[0].fields == [account])
        #expect(entry.groups[1].fields.first?.groupID == login.id)
        #expect(entry.groups[2].fields.isEmpty)
        #expect(entry.subtitle == "alice" && entry.matches("Login alice") && !entry.matches(secret.value))
        entry.fields.swapAt(1, 3)
        #expect(entry.groups[2].fields.first?.id == secret.id)
        let saved = try VaultFile.create(entries: [entry.normalized()])
        let backup = try VaultFile.open(saved.encryptedBackup(), restoring: true, lookup: { _ in saved.key })
        #expect(backup.entries == [entry])
        let copy = entry.emptyCopy()
        #expect(copy.groups[2].fields.first?.groupID == copy.groups[2].id)
        #expect(copy.fields.allSatisfy { $0.value.isEmpty })
        #expect(Set(copy.fields.map(\.id)).isDisjoint(with: entry.fields.map(\.id)))
        entry.apply(.server)
        #expect(entry.groups[2].fields.first?.value == secret.value)
        #expect(entry.groups[0].fields.count > 1)
    }

    @Test func reorderingGroupsMovesTheirFieldsAndUngroupKeepsValues() throws {
        let first = VaultField("Login", .heading)
        let second = VaultField("Keys", .heading)
        var entry = VaultEntry(title: "Demo", fields: [first, second])
        var a = VaultField("A", hidden: true)
        a.value = "secret"
        let b = VaultField("B")
        entry.add(a, to: first.id)
        entry.add(b, to: first.id)
        entry.move(a.id, to: first.id, slot: 2)
        #expect(entry.groups[1].fields.map(\.id) == [b.id, a.id])
        entry.move(first.id, to: nil, slot: 3)
        #expect(entry.fields.map(\.id) == [second.id, first.id, b.id, a.id])
        entry.move(a.id, to: second.id, slot: 0)
        #expect(entry.groups[1].fields.first?.groupID == second.id)
        let before = entry
        entry.move(a.id, to: UUID(), slot: 0)
        entry.move(first.id, to: second.id, slot: 1)
        entry.move(b.id, to: nil, slot: 7)
        #expect(entry == before)
        entry.ungroup(second.id)
        #expect(entry.groups[0].fields == [a])
        #expect(entry.groups[1].fields.first?.id == b.id)
        entry.ungroup(first.id)
        #expect(entry.fields == [a, b])
        #expect(try entry.normalized().fields == [a])
        entry.fields[0].groupID = UUID()
        #expect(throws: VaultError.invalid) { try entry.normalized() }
        entry.fields = [first, second, a]
        entry.fields[0].groupID = second.id
        #expect(throws: VaultError.invalid) { try entry.normalized() }
    }

    @Test func workspaceMenusKeepOnlyTheTriggerHighlightedUntilDismissal() async throws {
        let menus = HStack {
            Menu("Template") { Button("Login") {} }.workspaceMenu("Template")
            Menu("+") { Button("Text") {} }.workspaceMenu("Add")
            Menu("…") { Button("Edit") {} }.workspaceMenu("Options")
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: menus))
        window.setFrameOrigin(.init(x: -20000, y: -20000))
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(120))
        func targets(_ view: NSView) -> [WorkspaceMenuHover.Target] {
            if let target = view as? WorkspaceMenuHover.Target { return [target] }
            return view.subviews.flatMap { targets($0) }
        }
        let buttons = targets(try #require(window.contentView))
        try #require(buttons.count == 3)
        func event(_ type: NSEvent.EventType, over view: NSView) throws -> NSEvent {
            let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            return try #require(NSEvent.enterExitEvent(with: type, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, trackingNumber: 1, userData: nil))
        }
        let notifications = NotificationCenter.default
        for (index, button) in buttons.enumerated() {
            #expect(button.hitTest(.zero) == nil)
            let other = buttons[(index + 1) % buttons.count]
            button.mouseEntered(with: try event(.mouseEntered, over: button))
            #expect(button.hovered)
            let menu = NSMenu()
            notifications.post(name: NSMenu.didBeginTrackingNotification, object: menu)
            #expect(button.hovered)
            if index != 0 { button.mouseExited(with: try event(.mouseExited, over: other)) }
            other.mouseEntered(with: try event(.mouseEntered, over: other))
            let submenu = NSMenu()
            notifications.post(name: NSMenu.didBeginTrackingNotification, object: submenu)
            notifications.post(name: NSMenu.didEndTrackingNotification, object: submenu)
            #expect(buttons.filter(\.hovered) == [button])
            notifications.post(name: NSMenu.didEndTrackingNotification, object: menu)
            #expect(buttons.allSatisfy { !$0.hovered })
            other.mouseEntered(with: try event(.mouseEntered, over: button))
            #expect(buttons.allSatisfy { !$0.hovered })
        }
    }

    @Test func groupFormFocusesNameAndSubmitsOnlySelectedFieldsOnReturn() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let session = VaultSession(controller: env.controller, access: Keys().access())
        let fields = [VaultField("Account"), VaultField("Password", hidden: true)]
        for scheme in [ColorScheme.light, .dark] {
            let style = WorkspacePanelStyle(theme: scheme == .light ? .light : .dark,
                                            scheme: scheme, reduceTransparency: false)
            var result: (String, Set<UUID>)?
            let form = VaultGroupForm(fields: fields, initialMember: fields[1].id, session: session, style: style) {
                result = ($0, $1)
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: form.preferredColorScheme(scheme)))
            window.setFrameOrigin(.init(x: -20000, y: -20000))
            window.makeKeyAndOrderFront(nil)
            defer { window.orderOut(nil) }
            try await Task.sleep(for: .milliseconds(150))
            let input = try #require(window.firstResponder as? VaultTextInput.Editor)
            input.insertNewline(nil)
            #expect(result == nil)
            input.insertText("  Login  ", replacementRange: NSRange(location: 0, length: 0))
            input.insertNewline(nil)
            #expect(result?.0 == "Login")
            #expect(result?.1 == [fields[1].id])
        }
    }

    @Test func creatingGroupsPreservesOrderSecretsAndIndependentFields() throws {
        var login = VaultField("Account", summary: true)
        login.value = "demo"
        var secret = VaultField("Password", hidden: true)
        secret.value = "fixture"
        var website = VaultField("Website", .url)
        website.value = "example.com"
        var entry = VaultEntry(title: "Demo", fields: [login, website, secret])
        let id = entry.createGroup(named: "Login", including: [secret.id, login.id])
        login.groupID = id
        secret.groupID = id
        #expect(entry.groups[0].fields == [website])
        #expect(entry.groups[1].fields == [login, secret])
        #expect(entry.visibleGroups.map(\.id) == [nil, id])
        let other = entry.createGroup(named: "Other", including: [website.id, secret.id])
        #expect(entry.visibleGroups.map(\.id) == [id, other])
        #expect(entry.groups[2].fields.map(\.id) == [website.id, secret.id])
        #expect(try entry.normalized() == entry)
        let note = VaultField("Notes", .multiline)
        entry.add(note, to: nil)
        #expect(entry.fields.first == note)
        #expect(entry.visibleGroups.map(\.id) == [nil, id, other])
        let empty = entry.createGroup(named: "Empty", including: [])
        #expect(entry.groups.last?.id == empty && entry.groups.last?.fields.isEmpty == true)
        entry.move(login.id, to: nil, slot: 1)
        #expect(entry.groups[0].fields.map(\.id) == [note.id, login.id])
        #expect(entry.groups[1].fields.isEmpty)
    }

    @Test func temporaryDropAreaRestoresIndependentFieldsWithoutChangingGroupSlots() throws {
        let heading = VaultField("Login", .heading)
        let field = VaultField("User")
        var entry = VaultEntry(fields: [heading])
        entry.add(field, to: heading.id)
        let frames: [VaultRegion: CGRect] = [
            .group(nil): CGRect(x: 20, y: 0, width: 300, height: 42),
            .group(heading.id): CGRect(x: 20, y: 54, width: 300, height: 100),
            .field(field.id): CGRect(x: 28, y: 98, width: 284, height: 44)
        ]
        let drop = try #require(VaultDrop.target(at: CGPoint(x: 90, y: 20), movingGroup: false,
                                                groups: entry.groups, collapsed: [], frames: frames))
        #expect(drop.groupID == nil && drop.slot == 0)
        #expect(VaultDrop.target(at: CGPoint(x: 90, y: 20), movingGroup: true,
                                 groups: entry.groups, collapsed: [], frames: frames) == nil)
        entry.move(field.id, to: drop.groupID, slot: drop.slot)
        #expect(entry.groups[0].fields == [field])
    }

    @Test func dropSlotsFollowRowMidpointsAndCollapsedGroupBoundaries() throws {
        let a = VaultField("A", .heading)
        let b = VaultField("B", .heading)
        let row = VaultField("Value", .multiline)
        var entry = VaultEntry(fields: [a, b])
        entry.add(row, to: a.id)
        let frames: [VaultRegion: CGRect] = [
            .group(a.id): CGRect(x: 20, y: 10, width: 300, height: 180),
            .field(row.id): CGRect(x: 28, y: 60, width: 284, height: 114),
            .group(b.id): CGRect(x: 20, y: 202, width: 300, height: 48),
        ]
        func drop(_ y: CGFloat, whole: Bool = false, collapsed: Set<UUID?> = []) -> VaultDrop? {
            VaultDrop.target(at: CGPoint(x: 50, y: y), movingGroup: whole, groups: entry.groups,
                             collapsed: collapsed, frames: frames)
        }
        #expect(drop(110)?.slot == 0 && drop(120)?.slot == 1)
        #expect(drop(55, collapsed: [a.id])?.slot == 1)
        #expect(drop(225)?.groupID == b.id && drop(225)?.slot == 0)
        #expect(drop(60, whole: true)?.slot == 1 && drop(248, whole: true)?.slot == 3)
        #expect(drop(290) == nil)
    }

    @Test func searchAndSubtitleExcludeConcealedValuesNotesAndURLQueries() throws {
        var entry = VaultEntry(title: "工作", fields: VaultTemplate.login.fields)
        entry.fields[0].value = "account"
        entry.fields[1].value = "dont-find-me"
        entry.fields[2].value = "https://example.com/login?token=another-secret"
        entry.fields.append(.init("SSH", .heading))
        entry.fields.append(.init("Notes", .multiline))
        entry.fields[4].value = "private-note"
        #expect(entry.matches("ssh 工作"))
        #expect(entry.matches("example.com account"))
        #expect(!entry.matches("dont-find-me"))
        #expect(!entry.matches("another-secret"))
        #expect(!entry.matches("private-note"))
        entry.fields[0].hidden = true
        #expect(entry.subtitle == "example.com")
        #expect(!entry.matches("account"))
        entry.fields[2].value = "file:///etc/hosts"
        #expect(entry.fields[2].website == nil)
        entry.fields[2].value = "https://abc:xyz@example.com"
        #expect(entry.fields[2].website == nil)
    }

    @Test func encryptedBackupSurvivesMigrationAndRejectsDamageAndStaleWrites() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let url = env.root.appendingPathComponent("test.zavevault")
        var vault = try VaultFile.create()
        try vault.install(at: url)
        var entry = VaultEntry(title: "Private server", fields: VaultTemplate.ssh.fields)
        entry.fields[1].value = "key line 1\nkey line 2\n"
        let original = try entry.normalized()
        try vault.save([entry], at: url)
        let backup = try VaultFile.read(url)
        for value in [entry.title, entry.fields[1].value] {
            #expect(backup.range(of: Data(value.utf8)) == nil)
        }
        var restored = try VaultFile.open(backup, lookup: { _ in vault.key })
        #expect(restored.entries == [original])
        #expect(throws: VaultError.invalid) { try VaultFile.open(backup, lookup: { _ in SymmetricKey(size: .bits256) }) }
        var damaged = backup
        damaged[damaged.count - 1] ^= 1
        #expect(throws: VaultError.invalid) { try VaultFile.open(damaged, lookup: { _ in vault.key }) }
        #expect(throws: (any Error).self) { try restored.install(at: url) }
        entry.fields[1].value = "updated"
        try vault.save([entry], at: url)
        #expect(throws: VaultError.changed) { try restored.save([], at: url) }
        #expect(restored.entries == [original])
        try vault.merge(restored.entries, at: url)
        try vault.merge(restored.entries, at: url)
        #expect(vault.entries.count == 2)
        #expect(vault.entries[0].id != vault.entries[1].id)
        #expect(vault.entries.last?.fields == original.fields)
        #expect(try VaultFile.open(VaultFile.read(url), lookup: { _ in vault.key }).entries == vault.entries)
    }

    @Test func portableBackupRestoresOnAnotherMacWithoutAKeychainEntry() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let backup = env.root.appendingPathComponent("migration.zavevault")
        var entry = VaultEntry(title: "NAS", fields: VaultTemplate.server.fields)
        entry.fields[0].value = "nas.local"
        entry.fields[3].value = "example"
        let original = try VaultFile.create(entries: [entry.normalized()])
        let data = try original.encryptedBackup()
        try data.write(to: backup)
        let recovery = env.root.appendingPathComponent("test.zavekey")
        try original.backupKeyData.write(to: recovery)
        #expect(try VaultFile.open(data, restoring: true, lookup: { _ in original.key }).entries == original.entries)
        #expect(throws: VaultError.invalid) {
            try VaultFile.open(original.encrypted, lookup: { _ in SymmetricKey(data: original.backupKeyData) })
        }
        let session = VaultSession(controller: env.controller, access: Keys().access())
        session.restoring = backup
        await session.unlock()
        #expect(session.needsBackupKey && !session.exists && !FileManager.default.fileExists(atPath: session.url.path))
        await session.unlock(backupKeyURL: recovery)
        #expect(session.current?.title == "NAS")
        #expect(session.exists && session.file?.keyID != original.keyID)
        session.delete(entry.id)
        #expect(session.rows.isEmpty)
        #expect(try VaultFile.read(backup) == data)
        session.restoring = backup
        await session.unlock(backupKeyURL: recovery)
        #expect(session.rows.count == 1)
        session.lock()
        await session.unlock()
        #expect(session.current?.title == "NAS")
    }

    @Test func systemIdentityIsRequiredBeforeCreatingOrReadingTheVault() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let keys = Keys()
        var denied = keys.access()
        denied.verify = { _ in false }
        let refused = VaultSession(controller: env.controller, access: denied)
        await refused.unlock()
        #expect(refused.file == nil && !refused.exists && keys.values.withLock { $0.isEmpty })
        var unavailable = keys.access()
        unavailable.add = { _ in throw VaultError.device }
        let failed = VaultSession(controller: env.controller, access: unavailable)
        await failed.unlock()
        #expect(!FileManager.default.fileExists(atPath: failed.url.path))
        let working = VaultSession(controller: env.controller, access: keys.access())
        await working.unlock()
        let original = try #require(working.file?.encrypted)
        working.lock()
        let blocked = VaultSession(controller: env.controller, access: denied)
        await blocked.unlock()
        #expect(blocked.file == nil)
        let lost = VaultSession(controller: env.controller, access: Keys().access())
        await lost.unlock()
        #expect(lost.file == nil && !lost.needsLegacyPassword)
        #expect(try VaultFile.read(working.url) == original)
    }

    @Test func oldVaultMigratesOnceWithoutReplacingDataOnFailure() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        // An actual V1 file with one synthetic item.
        let old = try #require(Data(base64Encoded: "WmF2ZVZhdWx0MaiBjFMjK/9rXgFwHi8+h6d7AmFUoxYpNZBe4RjlVF2bQJrlfz2OUEew00evYfHBKbclMOylWT3YXVC80xLvqxVvbhlHEK4YxV8esfcEmXW6X/o0n1xn3NerJATQBmHYtX2zPUj4rc7wGojMjZJVUql6lFwAsplqlKNpJjXHM9JNY5CL1wdLSdSZT9EerLJGXerD94L5Rd9UzE11u0wXrd+KaPBqY1dc5LNZblU4nBgcAFHgSm60k06V3Hglj4MTa5ABlre/HeFdTFTut27jhmW9Q/iBDDPW0nNlLP/8GwTXUlvKUK8DbW+1KuwW0XM3p0EZwUk86s84d5KDgzFDfBXLx8bj3QacI96MXcJhSIHnfDpqBVa+82nW"))
        let url = env.root.appendingPathComponent("Vault.zavevault")
        try old.write(to: url)
        let keys = Keys()
        let session = VaultSession(controller: env.controller, access: keys.access())
        var failing = keys.access()
        failing.add = { _ in throw VaultError.device }
        let failedMigration = VaultSession(controller: env.controller, access: failing)
        failedMigration.legacyPassword = "test-only-vault-passphrase"
        await failedMigration.unlock()
        #expect(failedMigration.file == nil)
        #expect(try VaultFile.read(url) == old)
        await session.unlock()
        #expect(session.needsLegacyPassword)
        session.legacyPassword = "wrong"
        await session.unlock()
        #expect(session.file == nil && session.legacyPassword.isEmpty)
        #expect(try VaultFile.read(url) == old)
        session.legacyPassword = "test-only-vault-passphrase"
        await session.unlock()
        #expect(session.current?.fields.first?.value == "example fixture")
        #expect(try VaultFile.read(url) != old)
        session.lock()
        await session.unlock()
        #expect(session.current?.title == "Demo" && !session.needsLegacyPassword)
        let originalKey = try #require(Data(base64Encoded: "egFt/wJKbkb9I+VLmdumlk2hHlzQ/1X0X6U+eO532Ko="))
        let cached = try VaultFile.open(old, lookup: { _ in SymmetricKey(data: originalKey) })
        #expect(cached.entries == session.file?.entries)
    }

    @Test func draggingHandlesCancelsOrCommitsOnlyAtRelease() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let host = NativeLibraryController(controller: env.controller, vaultAccess: Keys().access())
        defer { host.close() }
        host.show()
        let window = host.window
        window.setFrameOrigin(.init(x: -20000, y: -20000))
        window.setContentSize(.init(width: 900, height: 570))
        host.showVault()
        await host.vault.unlock()
        let login = VaultField("登录信息", .heading)
        let api = VaultField("开发凭据", .heading)
        var entry = VaultEntry(title: "云服务控制台", fields: [login, api])
        var user = VaultField("账号", summary: true)
        user.value = "studio@example.com"
        var password = VaultField("密码", hidden: true)
        password.value = "demo-password"
        var url = VaultField("接口地址", .url)
        url.value = "api.example.com/v1"
        var token = VaultField("Token", hidden: true)
        token.value = "demo-token"
        entry.add(user, to: login.id)
        entry.add(password, to: login.id)
        entry.add(url, to: api.id)
        entry.add(token, to: api.id)
        host.vault.save(entry)
        host.vault.edit(entry)
        let root = try #require(window.contentView)
        try await Task.sleep(for: .milliseconds(180))
        func handles(_ view: NSView) -> [VaultGrip.Handle] {
            if let handle = view as? VaultGrip.Handle { return [handle] }
            return view.subviews.flatMap { handles($0) }
        }
        func center(_ view: NSView) -> CGPoint {
            view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        }
        func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                            clickCount: 1, pressure: 1))
        }
        let grips = handles(root).sorted { center($0).y > center($1).y }
        try #require(grips.count == 6)
        let source = grips[2]
        let target = center(grips[3])
        let frameView = try #require(root.superview)
        let hit = frameView.hitTest(center(source))
        #expect(hit === source)
        for cancel in [true, false] {
            window.sendEvent(try mouse(.leftMouseDown, at: center(source)))
            try await Task.sleep(for: .milliseconds(80))
            window.sendEvent(try mouse(.leftMouseDragged, at: CGPoint(x: target.x, y: center(source).y - 8)))
            try await Task.sleep(for: .milliseconds(70))
            window.sendEvent(try mouse(.leftMouseDragged, at: target))
            try await Task.sleep(for: .milliseconds(70))
            #expect(host.vault.draft == entry)
            if cancel {
                let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
                window.sendEvent(escape)
            }
            window.sendEvent(try mouse(.leftMouseUp, at: target))
            if cancel { #expect(host.vault.draft == entry) }
        }
        try await Task.sleep(for: .milliseconds(420))
        let moved = try #require(host.vault.draft)
        #expect(moved.groups[2].fields.map(\.id) == [password.id, url.id, token.id])
        #expect(moved.groups[1].fields.map(\.id) == [user.id])
        let reordered = handles(root).sorted { center($0).y > center($1).y }
        try #require(reordered.count == 6)
        let header = reordered[0]
        let end = center(reordered[5])
        window.sendEvent(try mouse(.leftMouseDown, at: center(header)))
        window.sendEvent(try mouse(.leftMouseDragged, at: end))
        try await Task.sleep(for: .milliseconds(80))
        window.sendEvent(try mouse(.leftMouseUp, at: end))
        try await Task.sleep(for: .milliseconds(420))
        let sorted = try #require(host.vault.draft)
        #expect(sorted.groups[1].id == api.id && sorted.groups[1].fields == moved.groups[2].fields)
        #expect(sorted.groups[2].id == login.id && sorted.groups[2].fields == moved.groups[1].fields)
        let firstHeader = handles(root).sorted { center($0).y > center($1).y }[0]
        var arrow = center(firstHeader)
        arrow.x += 32
        window.sendEvent(try mouse(.leftMouseDown, at: arrow))
        window.sendEvent(try mouse(.leftMouseUp, at: arrow))
        try await Task.sleep(for: .milliseconds(160))
        #expect(handles(root).count == 3)
        host.vault.lock()
        await host.vault.unlock()
        #expect(host.vault.draft == sorted)
    }

    @Test func nativeEditorSafelyChangesFieldCountAndLocksWhileMounted() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let host = NativeLibraryController(controller: env.controller, vaultAccess: Keys().access())
        defer { host.close() }
        host.show()
        let window = host.window
        window.setFrameOrigin(.init(x: -20000, y: -20000))
        window.setContentSize(.init(width: 900, height: 520))
        host.showVault()
        let vault = host.vault
        await vault.unlock()
        for title in ["First", "Second"] {
            var entry = VaultEntry(title: title, fields: VaultTemplate.login.fields)
            entry.fields[0].value = "account"
            vault.save(entry)
        }
        try await Task.sleep(for: .milliseconds(150))
        let arrow = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{f701}",
            charactersIgnoringModifiers: "\u{f701}", isARepeat: false, keyCode: 125))
        window.sendEvent(arrow)
        #expect(vault.current?.title == "First")
        vault.edit(vault.current)
        try await Task.sleep(for: .milliseconds(120))
        func editors(_ view: NSView) -> [NSTextView] {
            if let text = view as? NSTextView, !text.isFieldEditor { return [text] }
            return view.subviews.flatMap { editors($0) }
        }
        let root = try #require(window.contentView)
        let editor = try #require(editors(root).first { $0.string == "account" })
        #expect(editor.bounds.width > 0 && editor.bounds.height > 0)
        #expect(window.makeFirstResponder(editor))
        editor.selectAll(nil)
        editor.insertText("edited", replacementRange: editor.selectedRange())
        #expect(vault.draft?.fields.first?.value == "edited")
        editor.selectAll(nil)
        editor.copy(nil)
        #expect(ClipboardMonitor.containsVaultCopy(env.pasteboard))
        vault.draft?.apply(.ssh)
        try await Task.sleep(for: .milliseconds(100))
        vault.draft?.fields.removeFirst()
        try await Task.sleep(for: .milliseconds(100))
        vault.lock()
        try await Task.sleep(for: .milliseconds(150))
        #expect(vault.draft == nil && vault.current == nil)
        #expect(!editors(root).contains { $0.string == "edited" })
    }

    @Test func copyBypassesHistoryQueuePinsAndTranslationEvenWithFiltersOff() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let clipboard = env.controller.clipboard
        let queue = ClipboardQueue(clipboard: clipboard, listen: { _, _ in nil })
        queue.collect()
        try clipboard.copyVaultValue("fixture copy")
        #expect(ClipboardMonitor.containsVaultCopy(env.pasteboard))
        #expect(env.pasteboard.string(forType: .string) == "fixture copy")
        clipboard.poll()
        clipboard.resumeByUser()
        let restarted = ClipboardMonitor(store: env.store, pasteboard: env.pasteboard, accessPolicy: { .allowed })
        restarted.resumeByUser()
        #expect(try ClipboardMonitor.read(from: env.pasteboard) == nil)
        #expect(try clipboard.readTranslationText() == nil)
        #expect(env.store.records.isEmpty && queue.items.isEmpty)
        clipboard.clearVaultCopy()
        #expect(env.pasteboard.string(forType: .string) == nil)
        try clipboard.copyVaultValue("another value")
        env.pasteboard.clearContents()
        env.pasteboard.setString("replacement", forType: .string)
        clipboard.clearVaultCopy()
        #expect(env.pasteboard.string(forType: .string) == "replacement")
        clipboard.poll()
        #expect(queue.items.map(\.text) == ["replacement"])
        queue.clear()
    }

    @Test func lockingClearsSearchAndRevealedDataAndRecoversUnfinishedEdits() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let host = NativeLibraryController(controller: env.controller, vaultAccess: Keys().access())
        defer { host.close() }
        host.showVault()
        let vault = host.vault
        await vault.unlock()
        try #require(vault.file != nil)
        var entry = VaultEntry(title: "Demo", fields: VaultTemplate.api.fields)
        entry.fields[0].value = "demo secret"
        vault.save(entry)
        #expect(vault.rows.count == 1 && env.store.records.isEmpty)
        vault.edit(entry)
        vault.query = "Demo"
        vault.toggleReveal(entry.fields[0].id)
        host.windowDidResignKey(.init(name: NSWindow.didResignKeyNotification))
        #expect(vault.revealed == nil)
        vault.lock()
        #expect(vault.draft == nil && vault.file == nil && vault.rows.isEmpty && vault.query.isEmpty)
        await vault.unlock()
        #expect(vault.draft == entry)
        vault.edit(nil)
        #expect(host.setFilter(.all))
        #expect(!host.showingVault && vault.file == nil)
    }
}
