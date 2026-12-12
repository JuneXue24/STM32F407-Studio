import Foundation

public enum ModuleMigration {
    public static let legacy = "module-rack-v1"
    public static let backup = "module-rack-v1-backup-0.8"
    public static let current = "module-rack-v2"

    public static func decode(_ data: Data) throws -> [ModuleSpec] {
        let file = try JSONDecoder().decode(ModuleFile.self, from: data)
        guard file.version == 1 else { throw LabFailure("不支持模块文件版本 \(file.version)。") }
        return try WiringValidator.validate(file.modules)
    }

    // The presence of the new rack (including an explicitly empty one) is the migration marker.
    public static func load(defaults: UserDefaults) throws -> [ModuleSpec] {
        if let data = defaults.data(forKey: current) { return try decode(data) }
        guard defaults.object(forKey: current) == nil else { throw LabFailure("模块存储格式异常。") }
        var modules: [ModuleSpec] = []
        if let data = defaults.data(forKey: legacy) {
            if defaults.object(forKey: backup) == nil { defaults.set(data, forKey: backup) }
            modules = try decode(data)
        } else if defaults.object(forKey: legacy) != nil { throw LabFailure("旧模块存储格式异常。") }
        return try completeUpgrade(modules, defaults: defaults)
    }

    public static func repair(_ data: Data, defaults: UserDefaults) throws -> [ModuleSpec] {
        let checked = try decode(data)
        let key = defaults.object(forKey: current) == nil ? legacy : current
        if let original = defaults.object(forKey: key) {
            defaults.set(original, forKey: key + "-recovery-" + UUID().uuidString)
        }
        if key == legacy { return try completeUpgrade(checked, defaults: defaults) }
        try save(checked, defaults: defaults)
        return checked
    }

    private static func completeUpgrade(_ original: [ModuleSpec], defaults: UserDefaults) throws -> [ModuleSpec] {
        var modules = original
        for kind in [ModuleKind.flameSensor, .infraredSensor, .rotaryEncoder] where !modules.contains(where: { $0.kind == kind }) {
            var item = ModuleSpec.template(kind)
            item.enabled = false
            modules.append(item)
        }
        try save(modules, defaults: defaults)
        return modules
    }

    public static func save(_ modules: [ModuleSpec], defaults: UserDefaults) throws {
        let data = try JSONEncoder().encode(ModuleFile(modules: WiringValidator.validate(modules)))
        defaults.set(data, forKey: current)
    }
}
