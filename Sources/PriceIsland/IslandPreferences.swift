import Foundation
import Observation

enum IslandAppearance: String, CaseIterable, Codable, Identifiable {
    case light, dark, system

    var id: Self { self }

    var title: String {
        switch self {
        case .light: "浅色"
        case .dark: "深色"
        case .system: "跟随系统"
        }
    }
}

struct IslandOptions: Codable, Equatable {
    var appearance: IslandAppearance = .light
    var showsContract = true
    var showsCompactStatus = true
    var expandsOnHover = true
    var showsChart = true
    private var newsVisibility: Bool?

    var showsNews: Bool {
        get { newsVisibility ?? true }
        set { newsVisibility = newValue }
    }
}

@MainActor
@Observable
final class IslandPreferences {
    var options: IslandOptions {
        didSet {
            guard options != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(options), forKey: Self.key)
            onChange?(oldValue)
        }
    }

    @ObservationIgnored var onChange: ((IslandOptions) -> Void)?
    private let defaults: UserDefaults
    private static let key = "PriceIsland.preferences"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.data(forKey: Self.key),
           let options = try? JSONDecoder().decode(IslandOptions.self, from: saved) {
            self.options = options
        } else {
            options = IslandOptions()
        }
    }
}

struct IslandExpansion {
    var hovering = false
    var pinned = false

    func isExpanded(automatically: Bool) -> Bool {
        pinned || (automatically && hovering)
    }
}
