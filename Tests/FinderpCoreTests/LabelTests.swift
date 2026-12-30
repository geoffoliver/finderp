import Foundation
import Testing
@testable import FinderpCore

/// Labels are the Mac's own tags, so these check them the way other apps see them.
@Suite struct LabelTests {
    let red = FileTag(name: "Red", color: 6), blue = FileTag(name: "Blue", color: 4)

    /// As macOS reports it, without values kept from an earlier look.
    func system(_ url: URL) throws -> (tags: [String], label: Int) {
        let v = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.tagNamesKey, .labelNumberKey])
        return (v.tagNames ?? [], v.labelNumber ?? 0)
    }
    func item(_ url: URL) throws -> FileItem { try FileItem(url: URL(fileURLWithPath: url.path)) }

    @Test func labellingIsSeenByMacOSAndCanBeUndone() async throws {
        let b = try Bench(), file = try b.write("a"), folder = try b.t.folder("f")
        let result = await b.run(.label([file, folder], .add(red)))
        #expect(result.failures.isEmpty && result.undo?.action == .label && result.relocations.isEmpty)
        #expect(result.foldersToRead == [b.t.url.path])
        for url in [file, folder] {
            #expect(try system(url).tags == ["Red"] && system(url).label == 6)
            #expect(try item(url).tags == ["Red"] && item(url).labelColor == 6)
        }
        let undone = await b.run(.undo(try #require(result.undo)))
        for url in [file, folder] {
            #expect(try system(url).tags == [] && system(url).label == 0)
            #expect(try FileManager.default.attributesOfItem(atPath: url.path)[FileAttributeKey(rawValue: "NSFileExtendedAttributes")].map { "\($0)".contains("UserTags") } != true)
        }
        _ = await b.run(.undo(try #require(undone.undo)))
        #expect(try system(file).tags == ["Red"] && system(file).label == 6)
        #expect(b.read("a") == "text")
    }

    /// Apple's own way of setting tags takes the colour from custom ones.
    @Test func otherTagsKeepTheirNamesAndColours() async throws {
        let b = try Bench(), file = try b.write("a"), custom = FileTag(name: "Work", color: 3), plain = FileTag(name: "Later", color: 0)
        try TagStore.write(TagStore.State(tags: [custom, plain]), to: file)
        _ = await b.run(.label([file], .add(red)))
        #expect(try TagStore.read(file).tags == [custom, plain, red])
        #expect(try item(file).labelColor == 6)
        _ = await b.run(.label([file], .remove(name: "Red")))
        #expect(try TagStore.read(file).tags == [custom, plain])
        #expect(try item(file).labelColor == 3)
        // None takes away colours, not words.
        let cleared = await b.run(.label([file], .clear))
        #expect(try TagStore.read(file).tags == [plain] && item(file).labelColor == 0)
        _ = await b.run(.undo(try #require(cleared.undo)))
        #expect(try TagStore.read(file).tags == [custom, plain])
    }

    @Test func changingNothingLeavesNothingToUndo() async throws {
        let b = try Bench(), file = try b.write("a")
        #expect(await b.run(.label([file], .clear)).undo == nil)
        #expect(await b.run(.label([file], .remove(name: "Red"))).undo == nil)
        _ = await b.run(.label([file], .add(red)))
        #expect(await b.run(.label([file], .add(red))).undo == nil)
        #expect(try system(file).tags == ["Red"])
    }

    /// Files labelled long ago have a label and no list of tags.
    @Test func oldLabelsCountAsTags() async throws {
        let b = try Bench(), file = try b.write("a")
        try (file as NSURL).setResourceValue(4, forKey: .labelNumberKey)
        removexattr(file.path, TagStore.tagsName, 0)
        #expect(try item(file).labelColor == 4)
        _ = await b.run(.label([file], .add(red)))
        #expect(try Set(system(file).tags) == ["Blue", "Red"])
        let cleared = await b.run(.label([file], .clear))
        #expect(cleared.failures.isEmpty)
        #expect(try system(file).tags == [] && system(file).label == 0)
    }

    @Test func otherFinderInformationIsKept() async throws {
        let b = try Bench(), file = try b.write("a")
        var info = [UInt8]("TEXTttxt".utf8) + [UInt8](repeating: 0, count: 24)
        info[8] = 0x40
        #expect(setxattr(file.path, TagStore.infoName, info, 32, 0, 0) == 0)
        _ = await b.run(.label([file], .add(blue)))
        _ = await b.run(.label([file], .clear))
        var after = [UInt8](repeating: 0, count: 32)
        #expect(getxattr(file.path, TagStore.infoName, &after, 32, 0, 0) == 32)
        #expect(after == info)
    }

    @Test func aLinkIsLabelledAndNotItsOriginal() async throws {
        let b = try Bench(), file = try b.write("a"), link = try b.t.symlink("link", to: "a")
        let result = await b.run(.label([link], .add(red)))
        #expect(result.failures.isEmpty)
        #expect(try system(file).tags == [])
        #expect(try item(link).tags == ["Red"] && item(link).labelColor == 6)
        _ = await b.run(.label([file], .add(blue)))
        #expect(try item(link).tags == ["Red"])
    }

    @Test func lockedAndMissingItemsAreExplainedAndTheRestAreLabelled() async throws {
        let b = try Bench(), locked = try b.write("locked"), file = try b.write("a")
        chflags(locked.path, UInt32(UF_IMMUTABLE))
        defer { chflags(locked.path, 0) }
        let result = await b.run(.label([locked, b.url("gone"), file], .add(red)))
        #expect(result.failures.map(\.error) == [.locked(name: "locked"), .missing(name: "gone")])
        #expect(try item(locked).tags == [] && item(file).tags == ["Red"])
        _ = await b.run(.undo(try #require(result.undo)))
        #expect(try item(file).tags == [])
    }

    @Test func labellingKeepsTheDateModified() async throws {
        let b = try Bench(), file = try b.write("a"), before = try FileTree.info(file).st_mtimespec
        _ = await b.run(.label([file], .add(red)))
        let after = try FileTree.info(file).st_mtimespec
        #expect(before.tv_sec == after.tv_sec && before.tv_nsec == after.tv_nsec)
    }
}
