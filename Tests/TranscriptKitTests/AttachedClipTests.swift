import Foundation
import Testing

@testable import TranscriptKit

@Suite("A video sent with a message")
struct AttachedClipTests {
    private let path = "/home/m/.tailscode-server/attachments/s1/ab12cd34-a \"b\" & <c>.mov"

    private func clip(_ path: String) -> AttachedClip {
        AttachedClip(
            path: path, seconds: 23.44, width: 1260, height: 2736, hasSound: true,
            sheets: ["/s/sheet-1.jpg"], stills: [.init(at: 0, path: "/s/0000.0.jpg")],
            words: [ClipWords(at: 3.1, text: "when I tap here\nit jumps")], closer: "'/b/server' clip '/s/a.mov'")
    }

    @Test("the block comes back out as the video and the person's own words")
    func roundTrip() {
        let sent = "why does it jump?\n\nsecond line\n\n" + clip(path).note
        #expect(
            TranscriptFold.userParts(sent) == [
                .file(
                    FileRef(
                        path: path, mime: "video/quicktime",
                        filename: "a \"b\" & <c>.mov",
                        url: "/attachments/s1/ab12cd34-a \"b\" & <c>.mov")),
                .text("why does it jump?\n\nsecond line"),
            ])
    }

    @Test("a video without words is only the video, and two stay in order beside a picture")
    func several() {
        let two =
            "Attached image (use the Read tool to view it): /tmp/a.png\n"
            + clip("/tmp/a.mp4").note + "\n" + clip("/tmp/b.webm").note
        let parts = TranscriptFold.userParts(two)
        #expect(parts.count == 3)
        #expect(
            parts.compactMap { if case .file(let file) = $0 { file.mime } else { nil } } == [
                "image/png", "video/mp4", "video/webm",
            ])
    }

    @Test("words that only talk about the block stay words")
    func quoted() {
        for text in [
            "what is <attached-video path=\"/a.mov\"> for?", "<attached-video path=\"/a.mov\">\nnever closed",
            "<attached-video path=\"relative.mov\">\n</attached-video>",
        ] {
            #expect(TranscriptFold.userParts(text) == [.text(text)])
        }
    }

    @Test("a sent file goes by the name the person gave it, and any other by its own")
    func names() {
        #expect(SentFile.name(of: "/h/attachments/s1/ACDB591C-bug.mp4") == "bug.mp4")
        #expect(SentFile.name(of: "/h/work/s1/ACDB591C-bug.mp4") == "ACDB591C-bug.mp4")
        #expect(SentFile.name(of: "/h/attachments/s1/holidays-bug.mp4") == "holidays-bug.mp4")
        #expect(SentFile.name(of: "/h/attachments/s1/ACDB591C-") == "ACDB591C-")
        #expect(clip("/h/attachments/s1/ACDB591C-bug.mp4").note.contains("knows it as bug.mp4."))
    }

    @Test("times read as a clock")
    func clock() {
        #expect(AttachedClip.clock(7.4) == "0:07.4")
        #expect(AttachedClip.clock(59.96) == "1:00.0")
        #expect(AttachedClip.clock(3727.04) == "1:02:07.0")
    }
}
