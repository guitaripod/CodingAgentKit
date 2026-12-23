import Foundation

extension Array where Element == ChatMessage {
    /// The same transcript, with every message `held` already has in the storage `held` has it in.
    ///
    /// A server read answers the whole conversation in fresh strings, and a client keeps readings
    /// of the messages it was shown last: whether one moved is told at once where both states
    /// share a buffer and byte by byte where they do not. Installed as it was read, a transcript of
    /// forty megabytes was compared whole by everything that folds it, once for each of them. So a
    /// message that says what the held one says is the held one, and of a message that moved only
    /// the parts that moved are new.
    func keepingStorage(of held: [ChatMessage]) -> [ChatMessage] {
        guard !held.isEmpty, !isEmpty else { return self }
        var places: [String: Int] = [:]
        places.reserveCapacity(held.count)
        for (index, message) in held.enumerated() where places[message.id] == nil {
            places[message.id] = index
        }
        return map { message in
            guard let place = places[message.id] else { return message }
            return message.keepingStorage(of: held[place])
        }
    }
}

extension ChatMessage {
    fileprivate func keepingStorage(of held: ChatMessage) -> ChatMessage {
        var parts = parts
        var moved = parts.count != held.parts.count
        var places: [String: Int] = [:]
        for index in parts.indices {
            var place = index < held.parts.count && held.parts[index].id == parts[index].id ? index : nil
            if place == nil {
                if places.isEmpty {
                    for (index, part) in held.parts.enumerated() { places[part.id] = index }
                }
                place = places[parts[index].id]
                moved = true
            }
            if let place, held.parts[place] == parts[index] {
                parts[index] = held.parts[place]
            } else {
                moved = true
            }
        }
        var kept = self
        kept.parts = moved ? parts : held.parts
        return kept
    }
}
