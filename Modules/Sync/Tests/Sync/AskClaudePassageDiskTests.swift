import Foundation
import Testing
@testable import Sync

/// A saved chat keeps of a file only what went to Claude: a passage, an answer or a whole text
/// still waiting for a click is not written to the chat's file. Every number is made up.
@Suite struct AskClaudePassageDiskTests {

    private let passage = AskClaudePassage(fileName: "Passport.pdf", whereInFile: "page 1",
                                           text: "Passport No. A38291647", path: "/IDs/Passport.pdf",
                                           answer: "The number is A38291647", asked: "What is the number?",
                                           whole: "P<USA… A38291647 …", wholeWhere: "all 2 pages", wholeIsAll: true)

    @Test func nothingSharedKeepsNoneOfIt() throws {
        let kept = try #require(passage.keptForDisk(textSent: false, answerSent: false, wholeSent: false))
        let saved = String(decoding: try JSONEncoder().encode(kept), as: UTF8.self)
        #expect(!saved.contains("38291647"), "\(saved)")
        #expect(kept.fileName == "Passport.pdf" && kept.whereInFile == "page 1" && kept.asked == "What is the number?",
                "what the card says about the file stays")
        #expect(kept.notKept == true)
        #expect(passage.notKept == nil, "a card in the chat on screen is whole")
    }

    @Test func whatWentStays() throws {
        var answered = passage
        answered.answerSent = true
        let kept = try #require(answered.keptForDisk(textSent: false, answerSent: true, wholeSent: false))
        #expect(kept.answer == passage.answer && kept.answerSent == true)
        #expect(kept.text.isEmpty && kept.whole == nil)
        #expect(kept.wholeSent == nil, "a flag the card never set stays unset")
        #expect(kept.notKept == true, "the card says what wasn't kept")
        #expect(passage.keptForDisk(textSent: true, answerSent: true, wholeSent: true) == nil, "all of it went: kept as it is")
    }

    @Test func aGroupKeepsNothingOfAnUntickedFile() throws {
        var group = AskClaudeReadGroup(files: [passage, passage])
        group.unticked = [1]
        group.answersSent = true
        group.textSent = true
        group.wholeSent = true
        let kept = try #require(group.keptForDisk())
        #expect(kept.files[0] == passage, "the ticked file went whole")
        #expect(kept.files[1].text.isEmpty && kept.files[1].answer == nil && kept.files[1].whole == nil)
        let untouched = try #require(AskClaudeReadGroup(files: [passage]).keptForDisk(), "nothing went: something is stripped")
        #expect(untouched.files.first?.answer == nil && untouched.files.first?.notKept == true)
    }
}
