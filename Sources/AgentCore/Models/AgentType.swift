public enum AgentType: String, Sendable, Hashable, Codable, CaseIterable {
    case openCode
    case claudeCode
    case omp

    public var displayName: String {
        switch self {
        case .openCode: return "opencode"
        case .claudeCode: return "Claude Code"
        case .omp: return "Oh My Pi"
        }
    }

    /// The id a bridge hosts this agent under (``MachineAgent/id``), nil for the agent a bridge
    /// runs itself.
    public var hostedID: String? {
        switch self {
        case .openCode: return "opencode"
        case .claudeCode: return nil
        case .omp: return "omp"
        }
    }
}
