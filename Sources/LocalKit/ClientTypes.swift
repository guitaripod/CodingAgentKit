import AgentCore

/// The client's names for what the transcript reader has its own types of. `AgentCore` holds an enum
/// of the same name, so these cannot be reached through the module's.
typealias ClientToolCall = ToolCall
typealias ClientToolStatus = ToolStatus
typealias ClientCompaction = Compaction
typealias ClientBackgroundOutcome = BackgroundOutcome
