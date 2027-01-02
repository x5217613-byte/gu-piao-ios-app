import XCTest
import UIKit
import Vision

final class FilesAndAHInteractionTests: XCTestCase {
    private let filesFolder = "Backup-" + UUID().uuidString
    override func setUp() { super.setUp(); continueAfterFailure = false }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        guard let directory = ProcessInfo.processInfo.environment["GUPIAO_RENDER_DIR"] else {
            XCTFail("Missing evidence directory"); return
        }
        do {
            let output = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try shot.pngRepresentation.write(to: output.appendingPathComponent(name + ".png"))
        }
        catch { XCTFail("Evidence write failed: \(error)") }
    }
    private func require(_ condition: Bool, _ app: XCUIApplication, _ stage: String) throws {
        guard condition else {
            print("SYSTEM_FILES_BLOCKED stage=\(stage)\n\(app.debugDescription)")
            capture(app, "40-files--ui-blocked-" + stage)
            throw NSError(domain: "SystemFilesUI", code: 1, userInfo: [NSLocalizedDescriptionKey: stage])
        }
    }
    private func launch(research: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["GUPIAO_UI_TEST_MODE"] = "1"
        app.launchEnvironment["GUPIAO_UI_TEST_SESSION"] = UUID().uuidString
        app.launchEnvironment["GUPIAO_UI_TEST_LEDGER_CONTROLS"] = "1"
        if research { app.launchEnvironment["GUPIAO_UI_TEST_RESEARCH_FIXTURE"] = "1" }
        app.launch(); return app
    }
    private func reveal(_ element: XCUIElement, _ app: XCUIApplication) {
        for _ in 0..<18 {
            let scroll = app.scrollViews.firstMatch
            XCTAssertTrue(scroll.exists, app.debugDescription)
            let bottom = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : scroll.frame.maxY
            let top = app.navigationBars.firstMatch.frame.maxY
            if element.exists && element.isHittable && element.frame.minY >= top && element.frame.maxY <= bottom { return }
            if element.exists && element.frame.minY < top { scroll.swipeDown() }
            else { scroll.swipeUp() }
        }
        XCTAssertTrue(element.exists && element.isHittable, app.debugDescription)
    }
    private func named(_ names: [String], _ app: XCUIElement) -> XCUIElement {
        let predicate = NSCompoundPredicate(orPredicateWithSubpredicates: names.map {
            NSPredicate(format: "label == %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@", $0, $0 + ",", $0 + "，")
        })
        let button = app.buttons.matching(predicate).firstMatch
        if button.exists { return button }
        let cell = app.cells.matching(predicate).firstMatch
        if cell.exists { return cell }
        return app.descendants(matching: .any).matching(predicate).firstMatch
    }
    private func waitFor(_ names: [String], _ app: XCUIApplication, _ stage: String, within scope: XCUIElement? = nil) throws -> XCUIElement {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let item = self.named(names, scope ?? app)
            return item.exists && item.isHittable && item.isEnabled
        }, object: nil)
        try require(XCTWaiter.wait(for: [ready], timeout: 15) == .completed, app, stage)
        return named(names, scope ?? app)
    }
    private func openSave(_ app: XCUIApplication, phase: String) throws {
        let share = app.buttons["分享/保存备份文件"]; reveal(share, app); share.tap()
        // On reopen the remote host can show only a dimmed background for
        // about a minute. Wait for the sheet's content before resolving cells.
        let remote = app.otherElements["ActivityListView"].otherElements["ShareSheet.RemoteContainerView"]
        let activities = remote.collectionViews["activityCollectionView"]
        let close = remote.buttons["header.closeButton"]
        let presentationStart = ProcessInfo.processInfo.systemUptime
        let contentReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            activities.exists && close.exists
        }, object: nil)
        let presented = XCTWaiter.wait(for: [contentReady], timeout: 90) == .completed
        let presentationWait = ProcessInfo.processInfo.systemUptime - presentationStart
        print("SYSTEM_FILES_SHARE_CONTENT phase=\(phase) presented=\(presented) wait=\(presentationWait)")
        try require(presented, app, "share-content-" + phase)

        // Resolve the unique Files action inside the newly presented collection.
        // The caption can render before the activity becomes actionable.
        let save = activities.cells.matching(NSPredicate(
            format: "identifier == %@ AND label IN %@", "actionGroupCell",
            ["Save to Files", "存储到文件", "存储到“文件”"]
        )).element
        // Keep the original budget for the action, picker navigation and Save.
        let openBudget: TimeInterval = 15 + 20 + 30
        let shareStart = ProcessInfo.processInfo.systemUptime
        let actionReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            save.exists && save.isEnabled && save.isHittable
        }, object: nil)
        let hasAction = XCTWaiter.wait(for: [actionReady], timeout: openBudget) == .completed
        let actionWait = ProcessInfo.processInfo.systemUptime - shareStart
        print("SYSTEM_FILES_SHARE phase=\(phase) actionable=\(hasAction) wait=\(actionWait)")
        try require(hasAction, app, "save-action")
        capture(app, "40-files--ui-\(phase)-save-action")
        // Tap once within the selected Files action, never replay the tap
        // while the remote share sheet is handing off to the document picker.
        let icon = save.images["activityImageView"].firstMatch
        if icon.exists && icon.isHittable {
            print("SYSTEM_FILES_ACTION_TARGET cell=\(save.frame) icon=\(icon.frame)")
            icon.tap()
        } else { save.tap() }
        let navigation = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
        let pickerBudget = max(0, openBudget - actionWait)
        let start = ProcessInfo.processInfo.systemUptime
        let hasShell = pickerBudget > 0 ? navigation.waitForExistence(timeout: pickerBudget) : navigation.exists
        let shellWait = ProcessInfo.processInfo.systemUptime - start
        print("SYSTEM_FILES_HANDOFF phase=\(phase) shell=\(hasShell) wait=\(shellWait)")
        try require(hasShell, app, "save-picker-shell")
        print("SYSTEM_FILES_PICKER_SHELL\n\(app.debugDescription)")
        capture(app, "40-files--ui-\(phase)-picker-shell")
        let saveButton = navigation.buttons.matching(NSPredicate(format: "label IN %@", ["Save", "存储", "保存"])).firstMatch
        let canSave = {
            saveButton.exists && saveButton.isEnabled && saveButton.isHittable
        }
        // The outer predicate waiter can interrupt the remote hit test and
        // both XCTest retries. Give the live checks one uninterrupted pass.
        // Only spend the remaining transition budget if Save isn't ready yet.
        let checkStart = ProcessInfo.processInfo.systemUptime
        var readyToSave = canSave()
        let remaining = pickerBudget - shellWait - (ProcessInfo.processInfo.systemUptime - checkStart)
        if !readyToSave && remaining > 0 {
            let actionable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in canSave() }, object: nil)
            let result = XCTWaiter.wait(for: [actionable], timeout: remaining)
            readyToSave = result == .completed || (result == .timedOut && canSave())
        }
        print("SYSTEM_FILES_SAVE_READY phase=\(phase) actionable=\(readyToSave) wait=\(ProcessInfo.processInfo.systemUptime - checkStart)")
        try require(readyToSave, app, "save-picker")
        print("SYSTEM_FILES_SAVE_PICKER\n\(app.debugDescription)")
        capture(app, "40-files--ui-\(phase)-save-picker")
    }
    // The remote Files input window can draw the first-use tutorial while the
    // host AX tree exposes only an offscreen inputView. Never tap by position
    // alone. Require the actual tutorial and its single Continue caption.
    private func visibleTypingTutorial(_ app: XCUIApplication, field: XCUIElement) throws -> XCUICoordinate? {
        guard field.exists, field.isEnabled, field.isHittable,
              let image = app.screenshot().image.cgImage else { return nil }
        let height = image.height * 2 / 5
        let region = CGRect(x: 0, y: CGFloat(image.height - height), width: CGFloat(image.width), height: CGFloat(height))
        guard let keyboardImage = image.cropping(to: region) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: keyboardImage, options: [:]).perform([request])
        let lines = (request.results ?? []).compactMap { observation -> (String, CGRect)? in
            guard let text = observation.topCandidates(1).first, text.confidence >= 0.8 else { return nil }
            return (text.string.lowercased(), observation.boundingBox)
        }.sorted { $0.1.midY > $1.1.midY }
        let buttons = lines.filter { $0.0 == "continue" }
        guard buttons.count == 1, let box = buttons.first?.1 else { return nil }
        let message = lines.filter { $0.1.minY > box.maxY }.map { $0.0 }.joined(separator: " ")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard message.contains("speed up your typing by sliding your finger across the letters to compose a word"),
              field.exists else { return nil }
        let y = 1 - box.midY * region.height / CGFloat(image.height)
        return app.coordinate(withNormalizedOffset: CGVector(dx: box.midX, dy: y))
    }
    // Files can keep the entire keyboard in a remote window after Continue.
    // Only accept the enabled blue key with a white check, never a fixed tap
    // or a substitute for a disabled/non-hittable accessibility button.
    private func visibleFolderDone(_ app: XCUIApplication, field: XCUIElement) -> XCUICoordinate? {
        guard !app.keyboards.firstMatch.exists, !app.otherElements["UIContinuousPathIntroductionView"].exists,
              field.exists, field.isEnabled, field.isHittable,
              let image = app.screenshot().image.cgImage else { return nil }
        let x0 = image.width * 3 / 4, y0 = image.height * 11 / 12
        let w = image.width - x0, h = image.height - y0
        let crop = CGRect(x: CGFloat(x0), y: CGFloat(y0), width: CGFloat(w), height: CGFloat(h))
        guard let corner = image.cropping(to: crop),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(corner, in: CGRect(origin: .zero, size: crop.size))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        defer { withExtendedLifetime(context) {} }
        var left = w, right = -1, top = h, bottom = -1, blue = 0
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                guard pixels[i] < 70, pixels[i + 1] > 75, pixels[i + 1] < 175, pixels[i + 2] > 200 else { continue }
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
                blue += 1
            }
        }
        let width = right - left + 1, height = bottom - top + 1
        guard width * 10 >= w * 7, height * 10 >= h * 6, width * 10 > height * 17,
              width * 10 < height * 24, blue * 100 > width * height * 85 else { return nil }
        // Measure both strokes and their joint in units of the detected key height.
        let center = Double(left + right) / 2
        var white = 0, matched = 0, start = false, joint = false, end = false
        for y in (top + height / 6)...(bottom - height / 6) {
            for x in (left + width / 3)...(right - width / 3) {
                let i = (y * w + x) * 4
                guard min(pixels[i], pixels[i + 1], pixels[i + 2]) > 210 else { continue }
                white += 1
                let u = (Double(x) - center) / Double(height), v = Double(y - top) / Double(height)
                let stroke = 0.63 + (u < -0.05 ? 1.25 : -1.55) * (u + 0.05)
                guard abs(u) < 0.22, abs(v - stroke) < 0.06 else { continue }
                matched += 1
                if u < -0.13 { start = true }
                if abs(u + 0.05) < 0.03 { joint = true }
                if u > 0.12 { end = true }
            }
        }
        guard start, joint, end, matched * 100 > white * 88, field.exists else { return nil }
        let dx = (CGFloat(x0) + CGFloat(center)) / CGFloat(image.width)
        let dy = (CGFloat(y0) + CGFloat(top + bottom) / 2) / CGFloat(image.height)
        return app.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy))
    }
    private func localDocuments(_ app: XCUIApplication, phase: String) throws {
        // Navigate only through the actual system provider. No app-side Documents
        // write, URL injection, decoder call or test-owned picker is a substitute.
        let localRoot = app.otherElements.matching(NSPredicate(format: "identifier CONTAINS %@ AND identifier CONTAINS %@", "DOC.browsingRoot", "com.apple.FileProvider.LocalStorage")).firstMatch
        for _ in 0..<6 {
            if localRoot.exists { break }
            let picker = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "DOC.browsingRoot")).firstMatch
            let local = named(["On My iPhone", "在我的 iPhone 上", "我的 iPhone"], picker)
            if local.exists && local.isHittable { local.tap(); break }
            let navigation = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
            let browse = named(["Browse", "浏览", "Locations", "位置"], navigation)
            if browse.exists && browse.isHittable { browse.tap(); continue }
            let back = navigation.buttons["BackButton"]
            if back.exists && back.isHittable && !["Cancel", "取消"].contains(back.label) { back.tap(); continue }
            break
        }
        if phase == "save" {
            let more = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].buttons["OverflowBarButtonItem"]
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                more.exists && more.isEnabled && more.isHittable
            }, object: nil)
            try require(XCTWaiter.wait(for: [ready], timeout: 15) == .completed, app, "local-more")
            more.tap()
            // Files took ~13 s to present this menu. Resolve its unique command
            // once, then check interaction separately from the remote transition.
            let menu = app.collectionViews.containing(.button, identifier: "DOC.sortMenuButton.kind").element
            let create = menu.buttons.matching(NSPredicate(format: "label IN %@", ["New Folder", "新建文件夹"])).element
            let start = ProcessInfo.processInfo.systemUptime
            let appeared = create.waitForExistence(timeout: 15)
            print("SYSTEM_FILES_NEW_FOLDER appeared=\(appeared) wait=\(ProcessInfo.processInfo.systemUptime - start)")
            try require(appeared, app, "new-folder")
            let commandReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                create.isEnabled && create.isHittable
            }, object: nil)
            try require(XCTWaiter.wait(for: [commandReady], timeout: 15) == .completed, app, "new-folder-action")
            capture(app, "40-files--ui-new-folder-action")
            create.tap()
            // Files can leave either a selection or a caret after the default
            // name. The separate Save As field names the JSON file.
            let field = localRoot.collectionViews["File View"].textViews["DOC.inlineRenameField"]
            try require(field.waitForExistence(timeout: 5) && field.isEnabled, app, "folder-name")
            let introduction = app.otherElements["UIContinuousPathIntroductionView"]
            let done = app.keyboards.buttons["Done"]
            let keyboardReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                introduction.exists || (done.exists && done.isHittable)
            }, object: nil)
            let keyboardState = XCTWaiter.wait(for: [keyboardReady], timeout: 10)
            if keyboardState == .completed && introduction.exists {
                let proceed = try waitFor(["Continue", "继续"], app, "folder-keyboard-intro", within: introduction)
                proceed.tap()
                try require(introduction.waitForNonExistence(timeout: 5), app, "folder-keyboard-dismiss")
            } else if keyboardState == .timedOut {
                capture(app, "40-files--ui-remote-keyboard-intro")
                if let proceed = try visibleTypingTutorial(app, field: field) {
                    proceed.tap()
                    print("SYSTEM_FILES_KEYBOARD_INTRO source=visible-tutorial")
                } else {
                    try require(visibleFolderDone(app, field: field) != nil, app, "folder-keyboard")
                }
            } else {
                try require(keyboardState == .completed, app, "folder-keyboard")
            }
            let keyboardUsable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                !introduction.exists && done.exists && done.isHittable
            }, object: nil)
            let usable = XCTWaiter.wait(for: [keyboardUsable], timeout: 10)
            try require(usable == .completed || (usable == .timedOut && visibleFolderDone(app, field: field) != nil),
                        app, "folder-keyboard-ready")
            capture(app, "40-files--ui-folder-keyboard-ready")
            // The remote editor appended the first key to "untitled folder"
            // well after event synthesis returned. Clear the actual name and
            // send the replacement once, without tapping away the selection.
            try require(field.isEnabled && field.isHittable, app, "folder-name-initial")
            let initialName = try XCTUnwrap(field.value as? String)
            let deletes = String(repeating: XCUIKeyboardKey.delete.rawValue, count: initialName.count)
            field.typeText(deletes + filesFolder)
            let replaced = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                field.exists && (field.value as? String) == self.filesFolder
            }, object: nil)
            let result = XCTWaiter.wait(for: [replaced], timeout: 30)
            // Read again outside the predicate waiter, including when it
            // interrupted a pending AX query. Only the exact UUID name passes.
            let actualName = field.value as? String
            print("SYSTEM_FILES_RENAME initial=\(initialName) expected=\(filesFolder) actual=\(actualName ?? "<missing>") result=\(result.rawValue)")
            try require((result == .completed || result == .timedOut) && actualName == filesFolder,
                        app, "folder-name-replaced")
            capture(app, "40-files--ui-folder-name-replaced")
            let canFinish = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                done.exists && done.isEnabled && done.isHittable
            }, object: nil)
            let finish = XCTWaiter.wait(for: [canFinish], timeout: 15)
            if finish == .timedOut {
                try require((field.value as? String) == filesFolder, app, "folder-name-before-done")
                capture(app, "40-files--ui-remote-folder-done")
                let key = visibleFolderDone(app, field: field)
                try require(key != nil, app, "folder-create")
                key?.tap()
                print("SYSTEM_FILES_FOLDER_DONE source=visible-checkmark")
            } else {
                try require(finish == .completed, app, "folder-create")
                done.tap()
            }
            try require(field.waitForNonExistence(timeout: 10), app, "folder-rename-finished")
        }
        let folder = try waitFor([filesFolder], app, "local-random-folder", within: localRoot)
        folder.tap()
        print("SYSTEM_FILES_LOCAL_DOCUMENTS\n\(app.debugDescription)")
        capture(app, "40-files--ui-\(phase)-local-documents")
    }
    func test40SystemSaveToFilesCancelSaveReopenAndRestorePreviewCancel() throws {
        let app = launch()
        // launch() returning is not proof that the isolated fixture's AX nodes
        // exist. Capture before querying labels so an empty startup tree leaves
        // evidence even with continueAfterFailure disabled.
        capture(app, "40-files--ui-startup-before-ready")
        print("SYSTEM_FILES_STARTUP state=\(app.state.rawValue)\n\(app.debugDescription)")
        let hashNode = app.staticTexts["test-disk-hash"]
        let revisionNode = app.staticTexts["test-ledger-revision"]
        let more = app.tabBars.buttons["更多"]
        // A shared predicate deadline interrupted the first remote AX query
        // and both of XCTest's retries. Resolve each live node outside that
        // waiter, with one bounded existence wait only if it is still absent.
        func available(_ node: XCUIElement) -> Bool {
            node.exists || node.waitForExistence(timeout: 15)
        }
        let didBecomeReady = app.wait(for: .runningForeground, timeout: 15)
            && available(hashNode) && available(revisionNode) && available(more)
            && app.state == .runningForeground
        if !didBecomeReady {
            capture(app, "40-files--ui-startup-not-ready")
            print("SYSTEM_FILES_STARTUP_FAILED state=\(app.state.rawValue)\n\(app.debugDescription)")
        }
        try require(didBecomeReady, app, "startup-fixture-ready")
        let hash = hashNode.label
        let revision = revisionNode.label
        XCTAssertFalse(hash.isEmpty)
        XCTAssertEqual(hash.count, 64)
        XCTAssertTrue(hash.allSatisfy { $0.isHexDigit })
        XCTAssertFalse(revision.isEmpty)
        XCTAssertEqual(revision, "测试修订 1")
        more.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "备份与恢复")).firstMatch.tap()
        app.buttons["导出备份"].tap()
        let details = app.buttons["backup-export-details"]; reveal(details, app); details.tap()
        let expected = app.staticTexts["backup-export-integrity"].label
        let filename = app.staticTexts["backup-export-filename"].label
        XCTAssertTrue(expected.hasPrefix("v2|")); XCTAssertTrue(filename.hasSuffix(".json"))
        XCTAssertEqual(expected.split(separator: "|").count, 3)
        print("SYSTEM_FILES_EXPORTED filename=\(filename) integrity=\(expected)")

        try openSave(app, phase: "cancel")
        let navigation = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
        let cancel = navigation.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).element
        if cancel.exists && cancel.isEnabled && cancel.isHittable { cancel.tap() }
        else {
            // The observed local-location page exposes Browse, not Cancel, and
            // does not dismiss on a navigation-bar drag. Return through the
            // actual system BackButton and require an explicit cancel action.
            let browse = navigation.buttons["BackButton"]
            try require(browse.exists && browse.isHittable, app, "cancel-browse-back")
            browse.tap()
            // The remote Browse transition took ~42 s on the recorded runner.
            // Observe the unique button directly, without a full tree dump or
            // the generic lookup's repeated existence checks during transition.
            let start = ProcessInfo.processInfo.systemUptime
            let readyToCancel = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                cancel.exists && cancel.isEnabled && cancel.isHittable
            }, object: nil)
            let actionable = XCTWaiter.wait(for: [readyToCancel], timeout: 65) == .completed
            print("SYSTEM_FILES_CANCEL_ROOT actionable=\(actionable) wait=\(ProcessInfo.processInfo.systemUptime - start)")
            try require(actionable, app, "cancel-root-action")
            capture(app, "40-files--ui-cancel-browse-root")
            cancel.tap()
        }
        try require(app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].waitForNonExistence(timeout: 10), app, "save-cancel-dismiss")
        // A cancelled Save to Files must not become an externally-saved receipt.
        let shareSheet = app.otherElements["ActivityListView"].firstMatch
        let close = shareSheet.buttons["header.closeButton"].firstMatch
        if close.waitForExistence(timeout: 3) && close.isHittable { close.tap() }
        try require(shareSheet.waitForNonExistence(timeout: 5), app, "cancel-share-dismiss")
        _ = try waitFor(["分享/保存备份文件"], app, "cancel-return")
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision)
        XCTAssertFalse(app.staticTexts["外部文件已保存"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "打开分享不代表已另存")).firstMatch.exists)
        capture(app, "40-files--ui-save-cancel-no-receipt")

        try openSave(app, phase: "confirm")
        try localDocuments(app, phase: "save")
        let save = try waitFor(["Save", "存储", "保存"], app, "local-save-confirm", within: app.navigationBars["FullDocumentManagerViewControllerNavigationBar"])
        capture(app, "40-files--ui-before-system-save")
        save.tap()
        try require(app.buttons["分享/保存备份文件"].waitForExistence(timeout: 10), app, "system-save-return")
        capture(app, "40-files--ui-system-save-return")
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        // Switch to replace only to allow a same-account preview. Never confirm it.
        let mode = app.buttons["backup-restore-mode"]; reveal(mode, app); mode.tap()
        app.buttons["覆盖（保留安全边界）"].tap()
        let choose = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "选择备份恢复")).firstMatch
        reveal(choose, app); choose.tap()
        _ = try waitFor(["Cancel", "取消"], app, "reopen-picker", within: app.navigationBars["FullDocumentManagerViewControllerNavigationBar"])
        print("SYSTEM_FILES_REOPEN_PICKER\n\(app.debugDescription)")
        capture(app, "40-files--ui-reopen-picker")
        try localDocuments(app, phase: "reopen")
        let stem = String(filename.dropLast(5))
        let picker = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "DOC.browsingRoot")).firstMatch
        let file = picker.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", stem)).firstMatch
        try require(file.waitForExistence(timeout: 10) && file.isHittable, app, "saved-file-visible")
        capture(app, "40-files--ui-saved-file-visible")
        file.tap()
        try require(app.navigationBars["恢复预览"].waitForExistence(timeout: 10), app, "production-preview")
        let imported = app.buttons["backup-import-details"]; reveal(imported, app); imported.tap()
        let actual = app.staticTexts["backup-import-integrity"].label
        XCTAssertEqual(actual, expected, "Production fileImporter must read the exact bytes saved through system Files")
        XCTAssertEqual(app.staticTexts["backup-import-filename"].label, filename)
        print("SYSTEM_FILES_REOPEN_MATCH filename=\(filename) exported=\(expected) imported=\(actual)")
        capture(app, "41-files--ui-selected-byte-hash-version")
        let restoreCancel = app.buttons["取消，保留当前数据"]; reveal(restoreCancel, app); restoreCancel.tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
        XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision)
        capture(app, "40-files--ui-reopen-preview-cancel-unchanged")
    }

    func test08AHResearchAndReportKeepOriginalStockAndReadOnlyLedger() {
        for name in ["演示AH配对A股", "演示AH配对H股", "测试夹具ETF"] {
            let paired = name != "测试夹具ETF", app = launch(research: paired)
            let hash = app.staticTexts["test-disk-hash"].label
            let revision = app.staticTexts["test-ledger-revision"].label
            app.tabBars.buttons["自选"].tap()
            if name == "演示AH配对H股" { app.buttons["港股"].tap() }
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.tap()
            app.buttons["研究"].tap()
            for inReport in [false, true] {
                if inReport { let report = app.buttons["查看报告"]; reveal(report, app); report.tap() }
                if paired {
                    let entry = app.buttons["research-ah-entry"]; reveal(entry, app); entry.tap()
                    XCTAssertTrue(app.navigationBars["AH对照"].waitForExistence(timeout: 5))
                    let context = app.staticTexts["research-ah-stock-context"].label
                    XCTAssertTrue(context.contains(name))
                    XCTAssertTrue(context.contains(name == "演示AH配对A股" ? "601318" : "02318"))
                    XCTAssertTrue(context.contains(name == "演示AH配对A股" ? "CNY" : "HKD"))
                    XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "A股601318 / H股02318.HK")).firstMatch.exists)
                    capture(app, "08-ah--ui-\(name == "演示AH配对A股" ? "a" : "h")-\(inReport ? "report" : "research")-context")
                    app.navigationBars.buttons.element(boundBy: 0).tap()
                } else {
                    let unavailable = app.staticTexts["research-ah-not-applicable"]; reveal(unavailable, app)
                    XCTAssertTrue(unavailable.label.contains("不适用"))
                    XCTAssertFalse(app.buttons["research-ah-entry"].exists)
                    capture(app, "08-ah--ui-nonpair-\(inReport ? "report" : "research")")
                }
                XCTAssertEqual(app.staticTexts["test-disk-hash"].label, hash)
                XCTAssertEqual(app.staticTexts["test-ledger-revision"].label, revision)
            }
            app.terminate()
        }
    }
}
