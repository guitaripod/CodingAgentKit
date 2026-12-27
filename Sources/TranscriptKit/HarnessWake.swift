import Foundation

/// What set an agent going again when nobody typed: a finished job, another chat, a hook.
///
/// The harness starts work on each of these by itself, behind an answer the person has not read
/// yet. Read without a mark between them, the two are one turn, the later words are that turn's
/// answer and the earlier ones, usually the reply the person was waiting for, are filed away as a
/// step on the way to it. So each is a line of its own in the conversation, with a ``Notice``
/// beside the sentence that says whose line it is. The stream and the transcript both read it
/// here, and so say it in the same words.
public struct HarnessWake: Sendable, Equatable {
    public var words: String
    public var notice: Notice

    public init(words: String, notice: Notice) {
        self.words = words
        self.notice = notice
    }

    /// The line as a message of the conversation.
    public func message(id: String, at moment: Date) -> Message {
        Message(id: id, role: .user, parts: [.text(words)], createdAt: moment, notice: notice)
    }

    /// A turn the harness began for a reason it has not given.
    public static let unexplained = HarnessWake(
        words: "Background work finished.",
        notice: Notice(work: .agent, outcome: .completed, title: "work it had left running"))

    /// Background work that ended, from the sentence the harness reports it with.
    public static func work(
        summary: String?, outcome: BackgroundOutcome.Status, launcher: ToolCall? = nil
    ) -> HarnessWake? {
        let sentence = summary?.split(separator: "\n").first.map(String.init) ?? ""
        let work: Notice.Work
        if let launcher {
            work = launcher.name == "Bash" ? .command : .agent
        } else {
            work = sentence.lowercased().contains("command") ? .command : .agent
        }
        let title = quoted(in: sentence) ?? described(by: launcher) ?? sentence
        guard !title.isEmpty else { return nil }
        return HarnessWake(
            words: sentence.isEmpty ? title : sentence,
            notice: Notice(work: work, outcome: outcome, title: title))
    }

    /// Another chat's message, from the origin the harness stamps on the line and on the end of
    /// the turn it started. Nil for every other origin.
    public static func chat(origin: Any?) -> HarnessWake? {
        guard let origin = origin as? [String: Any], origin["kind"] as? String == "peer"
        else { return nil }
        let name = (origin["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = name.isEmpty ? "Another chat" : name
        return HarnessWake(
            words: "\(title) sent this chat a message.",
            notice: Notice(work: .agent, outcome: .completed, title: title))
    }

    /// A stop hook that sent the agent back to work, from what it told the agent.
    public static func hook(feedback: String) -> HarnessWake? {
        guard feedback.hasPrefix(hookMark) else { return nil }
        let name = hookName(in: feedback.dropFirst(hookMark.count)) ?? "Stop hook"
        return HarnessWake(
            words: "\(name) sent the agent back to work.",
            notice: Notice(work: .command, outcome: .completed, title: name))
    }

    private static let hookMark = "Stop hook feedback:"

    /// The script a hook's feedback names in brackets, without its folders and arguments.
    private static func hookName(in feedback: Substring) -> String? {
        let said = feedback.drop(while: \.isWhitespace)
        guard said.first == "[", let end = said.firstIndex(of: "]") else { return nil }
        let command = said[said.index(after: said.startIndex)..<end]
        guard let program = command.split(separator: " ").first,
            let name = program.split(separator: "/").last
        else { return nil }
        return String(name)
    }

    /// The name the harness put in quotes in its sentence.
    private static func quoted(in sentence: String) -> String? {
        guard let open = sentence.firstIndex(of: "\""), let close = sentence.lastIndex(of: "\""),
            open < close
        else { return nil }
        let name = sentence[sentence.index(after: open)..<close]
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// The description a launching call was given, when the sentence names nothing.
    private static func described(by call: ToolCall?) -> String? {
        guard let call, let data = call.input.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let said = object["description"] as? String
        else { return nil }
        let name = said.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}
