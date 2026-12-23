import Foundation
import Testing

@testable import TranscriptKit

@Suite("How long the person wants replies")
struct ReplyStyleTests {
    private let style = "Reply length chosen in Tailscode: telegram. Answer in at most two sentences."

    @Test("a style rides after the words and comes off whatever reads the prompt back")
    func roundTrip() {
        let sent = ReplyStyle.attach("why does the build fail?", style)
        #expect(sent.hasPrefix("why does the build fail?\n\n<reply-style>\n"))
        #expect(sent.hasSuffix("</reply-style>"))
        #expect(ReplyStyle.strip(sent) == "why does the build fail?")
        #expect(TranscriptParser.typedText(sent) == "why does the build fail?")
        #expect(TranscriptFold.userParts(sent) == [.text("why does the build fail?")])
    }

    @Test("a command is handed over as typed, and words that only mention the tag are left alone")
    func untouched() {
        #expect(ReplyStyle.attach("/compact", style) == "/compact")
        let quoted = "what does <reply-style> do? see </reply-style> in the docs"
        #expect(ReplyStyle.strip(quoted) == quoted)
        #expect(ReplyStyle.attach("hi", nil) == "hi")
    }

    @Test("a send that says nothing keeps the conversation's style and an empty one clears it")
    func stored() {
        #expect(ReplyStyle.stored(nil) == .none)
        #expect(ReplyStyle.stored("  ") == .some(nil))
        #expect(ReplyStyle.stored(style) == .some(style))
        #expect(ReplyStyle.stored(String(repeating: "a", count: 5_000))??.count == ReplyStyle.limit)
    }

    @Test("an attachment line and the style both come off a prompt read back")
    func withAttachment() {
        let prompt = "look\n\nAttached image (use the Read tool to view it): /tmp/attachments/s/a.png"
        let parts = TranscriptFold.userParts(ReplyStyle.attach(prompt, style))
        #expect(parts.count == 2)
        #expect(parts.last == .text("look"))
    }
}
