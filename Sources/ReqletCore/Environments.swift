import Foundation

/// 环境中的一个变量。`isSecret` 只影响管理面板的显示（值会被掩码），
/// 发送时仍以明文进入请求。
public struct EnvironmentVariable: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var value: String
    public var isSecret: Bool
    public var isEnabled: Bool

    public init(
        _ name: String = "",
        _ value: String = "",
        isSecret: Bool = false,
        isEnabled: Bool = true,
        id: UUID = UUID()
    ) {
        self.id = id
        self.name = name
        self.value = value
        self.isSecret = isSecret
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, value, isSecret, isEnabled
    }

    /// 新增字段缺席时给出默认值，避免以后扩展格式时旧文件无法读取。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        value = try container.decode(String.self, forKey: .value)
        isSecret = try container.decodeIfPresent(Bool.self, forKey: .isSecret) ?? false
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }
}

public struct RequestEnvironment: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var variables: [EnvironmentVariable]

    public init(id: UUID = UUID(), name: String = "", variables: [EnvironmentVariable] = []) {
        self.id = id
        self.name = name
        self.variables = variables
    }
}

/// 所有环境与当前激活环境。`activeID == nil` 表示 No Environment。
public struct EnvironmentStore: Hashable, Codable, Sendable {
    public var environments: [RequestEnvironment]
    public var activeID: UUID?

    public init(environments: [RequestEnvironment] = [], activeID: UUID? = nil) {
        self.environments = environments
        self.activeID = activeID
    }

    public var active: RequestEnvironment? {
        environments.first { $0.id == activeID }
    }

    /// 当前激活环境中启用且名称非空的变量。同名变量后者覆盖前者。
    public var activeVariables: [String: String] {
        guard let active else { return [:] }
        var result: [String: String] = [:]
        for variable in active.variables where variable.isEnabled {
            let name = variable.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            result[name] = variable.value
        }
        return result
    }
}
