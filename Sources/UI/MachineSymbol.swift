extension MachineKind {
    var symbol: String {
        switch self {
        case .laptop: "macbook"
        case .mini: "macmini"
        case .studio: "macstudio"
        case .desktop: "desktopcomputer"
        case .server: "server.rack"
        case .cloud: "cloud"
        case .other: "globe"
        }
    }
}
